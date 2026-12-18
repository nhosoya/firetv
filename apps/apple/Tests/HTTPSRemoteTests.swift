// Run from apps/apple. No keychain, ADB or real network calls.
import Foundation

private final class Stub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var posts: [String] = []
    static func waitForDown() async throws {
        let deadline = ContinuousClock.now + .seconds(1)
        while !lock.withLock({ posts.last?.hasSuffix(":keyDown") == true }) {
            precondition(ContinuousClock.now < deadline, "missing keyDown")
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    static func drain() -> [String] {
        lock.withLock {
            defer { posts.removeAll() }
            return posts
        }
    }

    private func checkPost(_ url: URL) {
        precondition(url.scheme == "https" && url.port == 8080 && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json; charset=utf-8")
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let n = stream.read(&buffer, maxLength: buffer.count)
                precondition(n >= 0)
                if n == 0 { break }
                data.append(contentsOf: buffer.prefix(n))
            }
        }
        var record = url.path + (url.query.map { "?" + $0 } ?? "")
        if !data.isEmpty {
            let payload = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            if url.path == "/v1/media" {
                precondition(payload["keyAction"] as? [String: String] == ["keyActionType": "keyDownUp"])
                record += ":" + (payload["direction"] as! String)
            } else {
                record += ":" + (payload["keyActionType"] as! String)
            }
        }
        Self.lock.withLock { Self.posts.append(record) }
    }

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
            else if token == "valid" { body = #"{"platformType":"android","osVersion":"test","turnstileVersion":"test"}"# }
            else if token == "error" { body = #"{"error":"denied"}"# }
            else if token == "other" { body = #"{"platformType":"other","osVersion":"1","turnstileVersion":"2"}"# }
            else { precondition(token == "malformed") }
        default:
            precondition(token == "valid")
            checkPost(url)
            if url.query == "action=dpad_left" { code = 500 }
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum HTTPSRemoteTests {
    @MainActor static func main() async throws {
        let allowed: [RemoteAction] = [.up, .down, .left, .right, .select, .back, .home, .menu,
                                       .volumeUp, .volumeDown, .mute]
        precondition(allowed.compactMap(\.httpsCommand) == HTTPSRemote.Key.allCases.map(HTTPSRemote.Command.key))
        let adb: [RemoteAction] = [.wake, .sleep, .stop, .volume(nil), .volume(1), .app,
                                   .number(.one), .guide, .speed13, .input, .launch(.recordings),
                                   .launch(.myviera), .skip30, .chapterPrev, .blue]
        precondition(adb.allSatisfy { $0.httpsCommand == nil })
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
        try await remote.send(.key(.right))
        do {
            try await remote.send(.key(.left))
            fatalError("accepted HTTP error")
        } catch HTTPSFailure.invalidResponse {}
        precondition(Stub.drain() == ["/v1/FireTV?action=dpad_right", "/v1/FireTV?action=dpad_left"])
        let taps: [RemoteAction] = [.volumeUp, .volumeDown, .mute, .playPause, .rewind, .fastForward]
        for action in taps { try await remote.send(action.httpsCommand!) }
        precondition(Stub.drain() == [
            "/v1/FireTV?action=volume_up", "/v1/FireTV?action=volume_down", "/v1/FireTV?action=mute",
            "/v1/media?action=play", "/v1/media?action=scan:back", "/v1/media?action=scan:forward"
        ])
        for app in TVApp.allCases {
            if let cmd = RemoteAction.launch(app).httpsCommand { try await remote.send(cmd) }
        }
        precondition(Stub.drain() == [
            "com.amazon.firebat", "com.netflix.ninja", "jp.co.tver.tvapp", "jp.unext.fire.player",
            "jp.happyon.android", "tv.abema", "com.disney.disneyplus", "com.amazon.firetv.youtube"
        ].map { "/v1/FireTV/app/" + $0 })
        try await holds(remote)
        try await recovery()
        for value in ["expired", "malformed", "error", "other"] {
            let invalid = session(value)
            defer { invalid.close() }
            do {
                try await invalid.check()
                fatalError("unexpected authentication")
            } catch HTTPSFailure.rejected where value == "expired" {
            } catch HTTPSFailure.invalidResponse where value != "expired" {}
        }
        print("HTTPS remote tests passed")
    }

    @MainActor static func recovery() async throws {
        let awake = "  mWakefulness=Awake\r\n"
        precondition(HTTPSRecovery.awake(Data(awake.utf8)))
        for state in ["", "Asleep", "Dreaming", "Dozing", "Awake extra", "Awake\nmWakefulness=Asleep"] {
            precondition(!HTTPSRecovery.awake(Data("mWakefulness=\(state)".utf8)))
        }

        // Each scenario runs the same recovery logic as a real reconnect.
        // No real credential, URLSession, clock delay or ADB connection.
        func scenario(_ failures: [Error], power: String = awake,
                      cancelAfterPower: Bool = false, loseStart: Bool = false,
                      expected: [String], succeeds: Bool) async {
            var calls = [String]()
            var errors = failures[...]
            var valid = true
            do {
                try await HTTPSRecovery.restore(
                    current: { valid },
                    check: {
                        calls.append("check")
                        if let error = errors.popFirst() { throw error }
                    },
                    mayStart: {
                        calls.append("power")
                        if cancelAfterPower { valid = false }
                        return HTTPSRecovery.awake(Data(power.utf8))
                    },
                    start: {
                        calls.append("start")
                        if loseStart { throw URLError(.networkConnectionLost) }
                    },
                    pause: { _ in }
                )
                precondition(succeeds)
            } catch { precondition(!succeeds) }
            precondition(calls == expected, "unexpected recovery path: \(calls)")
        }

        let refused = URLError(.cannotConnectToHost)
        let timeout = URLError(.timedOut)
        let offline: [Error] = [refused, timeout]
        let startup = ["check", "check", "power", "start"]
        await scenario([], expected: ["check"], succeeds: true)
        await scenario([URLError(.networkConnectionLost)], expected: ["check", "check"], succeeds: true)
        await scenario(offline, expected: startup + ["check"], succeeds: true)
        await scenario(offline + [refused], loseStart: true, expected: startup + ["check", "check"], succeeds: true)
        await scenario(offline + offline, expected: startup + ["check", "check"], succeeds: false)
        await scenario(offline, cancelAfterPower: true, expected: ["check", "check", "power"], succeeds: false)
        for power in ["mWakefulness=Asleep", "", "mWakefulness=Dreaming"] {
            await scenario(offline, power: power, expected: ["check", "check", "power"], succeeds: false)
        }
        for error in [HTTPSFailure.rejected, .certificate, .invalidResponse, .keychain] {
            await scenario([error], expected: ["check"], succeeds: false)
            await scenario([refused, error], expected: ["check", "check"], succeeds: false)
        }
        await scenario([URLError(.notConnectedToInternet)], expected: ["check"], succeeds: false)
    }

    @MainActor static func holds(_ remote: HTTPSRemote) async throws {
        let pair = ["/v1/FireTV?action=dpad_right:keyDown", "/v1/FireTV?action=dpad_right:keyUp"]
        for command in [HTTPSRemote.Command.key(.volumeUp), .key(.select), .playPause, .launch(.youtube)] {
            do {
                try await remote.send(command, hold: DirectionHold())
                fatalError("unsafe hold")
            } catch HTTPSFailure.invalidResponse {}
        }
        precondition(Stub.drain().isEmpty)
        let hold = DirectionHold()
        let task = Task { try await remote.send(.key(.right), hold: hold) }
        try await Stub.waitForDown()
        hold.end()
        hold.end()
        try await task.value
        precondition(Stub.drain() == pair)
        do {
            try await remote.send(.key(.left), hold: DirectionHold())
            fatalError("failed keyDown accepted")
        } catch HTTPSFailure.invalidResponse {}
        precondition(Stub.drain() == pair.map { $0.replacingOccurrences(of: "right", with: "left") })
        var edges: [String] = []
        try await DirectionHold().run(limit: .milliseconds(5)) { edges.append($0) }
        precondition(edges == ["keyDown", "keyUp"])
        let early = DirectionHold()
        early.end()
        do {
            try await early.run { _ in fatalError("sent after cancellation") }
            fatalError("expected cancellation")
        } catch is CancellationError {}
        let cancelled = Task { try await remote.send(.key(.right), hold: DirectionHold()) }
        try await Stub.waitForDown()
        cancelled.cancel()
        _ = await cancelled.result
        precondition(Stub.drain() == pair)
        let closing = Task { try await remote.send(.key(.right), hold: DirectionHold()) }
        try await Stub.waitForDown()
        remote.close()
        try await closing.value
        precondition(Stub.drain() == pair)
    }
}
