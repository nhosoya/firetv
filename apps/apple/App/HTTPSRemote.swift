import Foundation
import Security
import CryptoKit

struct DIALBinding: Codable, Equatable, Sendable {
    let location: String
    let digest: Data
}

struct RemoteCredential: Codable, Equatable, Sendable {
    let token: String
    let certificate: Data
    var dial: DIALBinding? = nil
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

// Bind the first PIN exchange to the presented leaf certificate. On subsequent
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
        case volumeUp = "volume_up", volumeDown = "volume_down", mute

        var isDirection: Bool {
            switch self {
            case .up, .down, .left, .right: true
            default: false
            }
        }
    }

    enum Scan: String { case forward, back }

    enum Command: Equatable {
        case key(Key), playPause, scan(Scan), launch(TVApp)
    }

    let host: String
    private let trust: RemoteTrust
    private let session: URLSession
    private var token: String?
    private(set) var credential: RemoteCredential?

    init(host: String, saved: RemoteCredential? = nil, configuration config: URLSessionConfiguration = .ephemeral) {
        self.host = host
        credential = saved
        token = saved?.token
        trust = RemoteTrust(saved?.certificate)
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 4
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    private var activeHold: DirectionHold?
    private var closing = false

    func close() {
        closing = true
        if let activeHold {
            // Let the pending release finish before invalidating this URLSession.
            activeHold.end()
        } else {
            session.invalidateAndCancel()
        }
    }

    private func request(_ path: String, body: [String: Any]? = nil, get: Bool = false,
                         media: Bool = false, edge: Bool = false) async throws -> Data {
        let base = media ? "/v1/media" : "/v1/FireTV"
        guard let url = URL(string: "https://\(host):8080" + base + path),
              url.host == host else { throw HTTPSFailure.invalidResponse }
        var req = URLRequest(url: url)
        if edge { req.timeoutInterval = 1 }
        if get { req.timeoutInterval = 1.5 }
        req.httpMethod = get ? "GET" : "POST"
        req.setValue("0987654321", forHTTPHeaderField: "X-Api-Key")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue(token, forHTTPHeaderField: "X-Client-Token") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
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

    // DIAL may wake the TV. Callers must confirm wakefulness or get explicit consent.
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
        let result = RemoteCredential(token: value, certificate: certificate)
        credential = result
        return result
    }

    func check() async throws {
        guard token != nil else { throw HTTPSFailure.rejected }
        let data = try await request("/status", get: true)
        // Validate the service response, never infer a model or individual TV from it.
        struct Status: Decodable {
            let platformType: String
            let osVersion: String
            let turnstileVersion: String
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: data),
              status.platformType == "android", !status.osVersion.isEmpty,
              !status.turnstileVersion.isEmpty else { throw HTTPSFailure.invalidResponse }
    }

    func send(_ command: Command, hold: DirectionHold? = nil) async throws {
        guard token != nil else { throw HTTPSFailure.rejected }
        guard !closing, activeHold == nil else { throw HTTPSFailure.invalidResponse }
        if let hold {
            guard case .key(let key) = command, key.isDirection else { throw HTTPSFailure.invalidResponse }
            activeHold = hold
            defer {
                activeHold = nil
                if closing { session.invalidateAndCancel() }
            }
            try await hold.run { edge in
                _ = try await self.request("?action=" + key.rawValue,
                                           body: ["keyActionType": edge], edge: true)
            }
            return
        }
        switch command {
        case .key(let key):
            _ = try await request("?action=" + key.rawValue)
        case .playPause:
            _ = try await request("?action=play", media: true)
        case .scan(let direction):
            _ = try await request("?action=scan", body: [
                "direction": direction.rawValue, "keyAction": ["keyActionType": "keyDownUp"]
            ], media: true)
        case .launch(let app):
            guard let package = app.httpsPackage else { throw HTTPSFailure.invalidResponse }
            _ = try await request("/app/" + package)
        }
    }
}

// One physical press owns one down/up pair. Releasing during keyDown or closing
// the connection must not lose the keyUp, even if the down response is lost.
@MainActor
final class DirectionHold {
    private(set) var ended = false
    private var used = false
    private var wait: Task<Void, Never>?

    func end() {
        ended = true
        wait?.cancel()
    }

    func run(limit: Duration = .seconds(2), send: @escaping @MainActor (String) async throws -> Void) async throws {
        guard !used, !ended, !Task.isCancelled else { throw CancellationError() }
        used = true
        let deadline = ContinuousClock.now + limit
        var failure: Error?
        do {
            try await send("keyDown")
            if !ended {
                let timer = Task<Void, Never> { try? await Task.sleep(until: deadline, clock: .continuous) }
                wait = timer
                await withTaskCancellationHandler {
                    await timer.value
                } onCancel: {
                    timer.cancel()
                }
                wait = nil
            }
        } catch { failure = error }
        // An unstructured task can release even when the caller was cancelled.
        try await Task { try await send("keyUp") }.value
        if let failure { throw failure }
    }
}

extension TVApp {
    var httpsPackage: String? {
        switch self {
        case .recordings, .myviera: nil // These require an exact Activity.
        case .primevideo, .netflix, .tver, .unext, .hulu, .abema, .disneyplus, .youtube:
            target.component.split(separator: "/").first.map(String.init)
        }
    }
}

extension RemoteAction {
    var httpsCommand: HTTPSRemote.Command? {
        switch self {
        case .up: .key(.up)
        case .down: .key(.down)
        case .left: .key(.left)
        case .right: .key(.right)
        case .select: .key(.select)
        case .back: .key(.back)
        case .home: .key(.home)
        case .menu: .key(.menu)
        case .volumeUp: .key(.volumeUp)
        case .volumeDown: .key(.volumeDown)
        case .mute: .key(.mute)
        case .playPause: .playPause
        case .rewind: .scan(.back)
        case .fastForward: .scan(.forward)
        case .launch(let app) where app.httpsPackage != nil: .launch(app)
        default: nil
        }
    }
}

// Recovery can only check status and start the service. It has no access to
// key actions or PIN registration, even after ambiguous delivery.
@MainActor
struct HTTPSRecovery {
    static func awake(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "mWakefulness=Awake"
    }

    static func transient(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.cannotConnectToHost, .networkConnectionLost, .timedOut].contains(error.code)
    }

    // Require a fresh power reading just before DIAL. A status-only retry
    // avoids starting an already responsive service after a stale connection.
    static func restore(
        current: () -> Bool,
        check: () async throws -> Void,
        mayStart: () async -> Bool,
        start: () async throws -> Void,
        pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws {
        func validate() throws {
            try Task.checkCancellation()
            guard current() else { throw CancellationError() }
        }
        func probe() async throws {
            try validate()
            try await check()
            try validate()
        }
        do {
            try await probe()
            return
        } catch where transient(error) {}
        try await pause(.milliseconds(300))
        do {
            try await probe()
            return
        } catch where transient(error) {
            try validate()
            guard await mayStart() else { throw error }
        }
        try validate()
        // A lost response doesn't tell us whether the service started.
        do { try await start() } catch where transient(error) {}
        try await pause(.milliseconds(600))
        do {
            try await probe()
        } catch where transient(error) {
            try await pause(.milliseconds(1400))
            try await probe()
        }
    }
}
