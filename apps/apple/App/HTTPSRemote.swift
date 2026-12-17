import Foundation
import Security
import CryptoKit

struct RemoteCredential: Codable, Equatable, Sendable {
    let token: String
    let certificate: Data
}

enum HTTPSFailure: Error {
    case keychain, certificate, rejected, invalidResponse
}

enum RemoteKeychain {
    private static func query(_ host: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.nhosoya.tvia.https.v1",
            kSecAttrSynchronizable as String: false
        ]
        if let host {
            q[kSecAttrAccount as String] = Data(SHA256.hash(data: Data(host.utf8))).base64EncodedString()
        }
        return q
    }

    static func load(_ host: String) throws -> RemoteCredential? {
        var q = query(host)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? JSONDecoder().decode(RemoteCredential.self, from: data),
              !value.token.isEmpty, value.certificate.count == 32 else { throw HTTPSFailure.keychain }
        return value
    }

    static func save(_ value: RemoteCredential, for host: String) throws {
        var q = query(host)
        let data = try JSONEncoder().encode(value)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(attrs) { _, new in new }
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw HTTPSFailure.keychain }
        } else if status != errSecSuccess { throw HTTPSFailure.keychain }
    }

    static func forget(_ host: String? = nil) throws {
        let status = SecItemDelete(query(host) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HTTPSFailure.keychain }
    }
}

// Bind the first PIN exchange to one self-signed certificate. On subsequent
// connections reject changes in the TLS handshake, before sending the token.
final class RemoteTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var digest: Data?
    private var mismatch = false
    var certificate: Data? { lock.withLock { digest } }
    var changed: Bool { lock.withLock { mismatch } }

    init(_ saved: Data?) { digest = saved }

    func accept(_ value: Data) -> Bool {
        lock.withLock {
            if digest == nil { digest = value }
            if digest != value { mismatch = true }
            return !mismatch
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              accept(Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data))) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class HTTPSRemote {
    enum Key: String, CaseIterable {
        case up = "dpad_up", down = "dpad_down", left = "dpad_left", right = "dpad_right"
        case select, back, home, menu
    }

    let host: String
    private let trust: RemoteTrust
    private let session: URLSession
    private var token: String?

    init(host: String, saved: RemoteCredential? = nil, configuration config: URLSessionConfiguration = .ephemeral) {
        self.host = host
        token = saved?.token
        trust = RemoteTrust(saved?.certificate)
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 4
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    func close() { session.invalidateAndCancel() }

    private func request(_ path: String, body: [String: String]? = nil, get: Bool = false) async throws -> Data {
        guard let url = URL(string: "https://\(host):8080/v1/FireTV" + path),
              url.host == host else { throw HTTPSFailure.invalidResponse }
        var req = URLRequest(url: url)
        req.httpMethod = get ? "GET" : "POST"
        req.setValue("0987654321", forHTTPHeaderField: "X-Api-Key")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue(token, forHTTPHeaderField: "X-Client-Token") }
        if let body { req.httpBody = try JSONEncoder().encode(body) }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw HTTPSFailure.invalidResponse }
            if [401, 403].contains(http.statusCode) { throw HTTPSFailure.rejected }
            guard http.statusCode == 200, data.count <= 65536 else { throw HTTPSFailure.invalidResponse }
            return data
        } catch {
            if trust.changed { throw HTTPSFailure.certificate }
            throw error
        }
    }

    // Explicit only. DIAL may wake the TV. Never attach a token to plain HTTP.
    func startService() async throws {
        guard let url = URL(string: "http://\(host):8009/apps/FireTVRemote"),
              url.host == host else { throw HTTPSFailure.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw HTTPSFailure.invalidResponse
        }
    }

    func displayPIN() async throws {
        guard token == nil else { throw HTTPSFailure.invalidResponse }
        _ = try await request("/pin/display", body: ["friendlyName": "Tvia"])
    }

    static func validPIN(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    func verify(_ pin: String) async throws -> RemoteCredential {
        guard token == nil, Self.validPIN(pin), let certificate = trust.certificate else {
            throw HTTPSFailure.invalidResponse
        }
        let data = try await request("/pin/verify", body: ["pin": pin])
        struct Reply: Decodable { let description: String }
        let value = try JSONDecoder().decode(Reply.self, from: data).description
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else { throw HTTPSFailure.rejected }
        token = value
        try await check()
        return RemoteCredential(token: value, certificate: certificate)
    }

    func check() async throws {
        guard token != nil else { throw HTTPSFailure.rejected }
        let data = try await request("/status", get: true)
        guard let status = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              !status.isEmpty else { throw HTTPSFailure.invalidResponse }
    }

    func send(_ key: Key) async throws {
        guard token != nil else { throw HTTPSFailure.rejected }
        _ = try await request("?action=" + key.rawValue)
    }
}

extension RemoteAction {
    var httpsKey: HTTPSRemote.Key? {
        switch self {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .select: .select
        case .back: .back
        case .home: .home
        case .menu: .menu
        default: nil
        }
    }
}
