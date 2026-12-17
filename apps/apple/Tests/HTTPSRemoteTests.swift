// Run from apps/apple. No keychain, ADB or real network calls.
import Foundation

private final class Stub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let token = request.value(forHTTPHeaderField: "X-Client-Token")
        var code = 200
        var body = "{}"
        switch url.path {
        case "/apps/FireTVRemote":
            precondition(url.scheme == "http" && url.port == 8009 && request.httpMethod == "POST")
            precondition(token == nil && request.value(forHTTPHeaderField: "X-Api-Key") == nil)
            code = 201
        case "/v1/FireTV/status":
            precondition(url.scheme == "https" && url.port == 8080 && request.httpMethod == "GET")
            if token == "expired" { code = 403 }
            else if token == "valid" { body = #"{"osVersion":"test"}"# }
            else { precondition(token == "malformed") }
        case "/v1/FireTV":
            precondition(token == "valid" && url.scheme == "https" && request.httpMethod == "POST")
            precondition(url.query == "action=dpad_left" || url.query == "action=dpad_right")
            if url.query == "action=dpad_left" { code = 500 }
        default: fatalError("unexpected request")
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum HTTPSRemoteTests {
    @MainActor static func main() async throws {
        let allowed: [RemoteAction] = [.up, .down, .left, .right, .select, .back, .home, .menu]
        precondition(allowed.compactMap(\.httpsKey) == HTTPSRemote.Key.allCases)
        let adb: [RemoteAction] = [.wake, .sleep, .mute, .volumeUp, .volumeDown, .volume(1), .app,
                                   .number(.one), .guide, .speed13, .input, .launch(.youtube), .blue]
        precondition(adb.allSatisfy { $0.httpsKey == nil })
        precondition(HTTPSRemote.validPIN("0123"))
        for bad in ["", " 123", "12345", "１２３４", "12a3"] {
            precondition(!HTTPSRemote.validPIN(bad))
        }
        let a = Data(repeating: 1, count: 32)
        let b = Data(repeating: 2, count: 32)
        let first = RemoteTrust(nil)
        precondition(first.accept(a) && first.accept(a) && first.certificate == a)
        let next = RemoteTrust(first.certificate)
        precondition(!next.accept(b) && next.changed && !next.accept(a))

        func session(_ token: String) -> HTTPSRemote {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [Stub.self]
            return HTTPSRemote(host: "192.0.2.1", saved: RemoteCredential(token: token, certificate: a), configuration: config)
        }
        let remote = session("valid")
        defer { remote.close() }
        try await remote.startService()
        try await remote.check()
        try await remote.send(.right)
        do {
            try await remote.send(.left)
            fatalError("accepted HTTP error")
        } catch HTTPSFailure.invalidResponse {}
        for value in ["expired", "malformed"] {
            let invalid = session(value)
            defer { invalid.close() }
            do {
                try await invalid.check()
                fatalError("unexpected authentication")
            } catch HTTPSFailure.rejected where value == "expired" {
            } catch HTTPSFailure.invalidResponse where value == "malformed" {}
        }
        print("HTTPS remote tests passed")
    }
}
