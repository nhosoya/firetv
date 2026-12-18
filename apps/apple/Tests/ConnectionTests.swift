import Foundation
import SwiftUI

private actor StubLink: TVLink {
    let reachable: Bool
    let model: String
    var commands = [String]()
    var timeouts = [TimeInterval]()
    var closed = false
    private var blocked = false
    func blockModel(_ value: Bool) { blocked = value }

    init(reachable: Bool = true, model: String = "AFTTOR001") {
        self.reachable = reachable
        self.model = model
    }

    func connect(timeout: TimeInterval, throwOnUnauthorised: Bool, useTls: Bool) async throws -> Bool {
        timeouts.append(timeout)
        precondition(throwOnUnauthorised == (timeout == 2))
        return reachable
    }

    func isConnectionEstablished() -> Bool { !closed }
    func isConnected() -> Bool { !closed }
    func close() { closed = true }
    func read(_ command: String) async throws -> Data {
        commands.append(command)
        if command == "getprop ro.product.model" {
            while blocked && !closed { try await Task.sleep(for: .milliseconds(5)) }
            return Data(model.utf8)
        }
        if command.hasPrefix("dumpsys window displays") {
            return Data("mCurrentFocus=Window{abc u0 example/.Main}".utf8)
        }
        precondition(command == RemoteAction.right.keyCommand || command == RemoteAction.wake.keyCommand)
        return Data()
    }
}

@MainActor private final class StubSearch: TVSearch {
    var finish: (([TVCandidate], Bool) -> Void)?
    var count = 0
    func start(_ finish: @escaping ([TVCandidate], Bool) -> Void) {
        count += 1
        self.finish = finish
    }
    func cancel() { finish = nil }
}

private final class SlowStatus: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.httpMethod == "GET" && request.url?.path == "/v1/FireTV/status")
        // Leave the status request pending until the app disconnects.
    }
    override func stopLoading() {}
}

private final class StatusAndKeys: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var posts: [String] = []
    static func drain() -> [String] {
        lock.withLock {
            defer { posts.removeAll() }
            return posts
        }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(request.value(forHTTPHeaderField: "X-Client-Token") == "stub")
        let status = url.path == "/v1/FireTV/status"
        precondition(request.httpMethod == (status ? "GET" : "POST"))
        if !status {
            Self.lock.withLock { Self.posts.append(url.query!) }
        }
        let code = url.query == "action=dpad_left" ? 500 : 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"platformType":"android","osVersion":"test","turnstileVersion":"test"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private actor Links {
    var clients: [StubLink]
    init(_ clients: [StubLink]) { self.clients = clients }
    func take() -> StubLink { clients.removeFirst() }
}

@main @MainActor struct ConnectionTests {
    static func remote(_ host: String) -> HTTPSRemote {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatusAndKeys.self]
        return HTTPSRemote(host: host, saved: .init(token: "stub", certificate: Data(count: 32)), configuration: config)
    }

    static func dialTests(_ store: UserDefaults) async throws {
        let host = store.stringArray(forKey: "verifiedTVAddresses")!.first!
        let uuid = "uuid:12345678-1234-1234-1234-123456789abc"
        let service = "urn:dial-multiscreen-org:service:dial:1"
        let location = "http://\(host):50001/description.xml"
        let packet = ["NOTIFY * HTTP/1.1", "NT: \(service)", "NTS: ssdp:alive",
                      "USN: \(uuid)::\(service)", "LOCATION: \(location)", "", ""].joined(separator: "\r\n")
        let binding = DIALIdentity.parse(packet, host: host)!
        precondition(binding.location == location && binding.digest.count == 32)
        for bad in ["https://\(host):50001/x.xml", "http://\(host):5555/../x.xml",
                    "http://\(host):50001/x.xml?data", "http://\(host)@127.0.0.1:50001/x.xml",
                    "http://192.168.1.9:50001/x.xml", "http://\(host):80/x.xml"] {
            precondition(DIALIdentity.parse(packet.replacingOccurrences(of: location, with: bad), host: host) == nil)
        }
        let xml = "<root><device><manufacturer>Panasonic</manufacturer><modelName>TV-55Z95A</modelName><UDN>\(uuid)</UDN></device></root>"
        try DIALIdentity.validate(Data(xml.utf8), digest: binding.digest)
        for invalid in [xml.replacingOccurrences(of: "Panasonic", with: "Other"),
                        xml.replacingOccurrences(of: "TV-55Z95A", with: "TV-55Z90A"),
                        xml.replacingOccurrences(of: uuid, with: "uuid:" + UUID().uuidString),
                        "<!DOCTYPE root>" + xml, xml.replacingOccurrences(of: "<device>", with: "<device><UDN>bad</UDN>")] {
            do {
                try DIALIdentity.validate(Data(invalid.utf8), digest: binding.digest)
                fatalError("unexpected DIAL identity")
            } catch is DIALIdentity.Failure {}
        }
        let legacy = Data(#"{"token":"stub","certificate":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}"#.utf8)
        var credential = try JSONDecoder().decode(RemoteCredential.self, from: legacy)
        precondition(credential.dial == nil)
        var dial = DIALIdentity(lookup: { _, _ in }, learn: { _ in binding }, persist: { peer, old, value in
            precondition(peer == host && old == credential && value == binding)
            credential.dial = value
        })
        func saved(_ address: String) -> HTTPSRemote {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StatusAndKeys.self]
            return HTTPSRemote(host: address, saved: credential, configuration: config)
        }
        let first = StubLink()
        let second = StubLink()
        let links = Links([first, second])
        let tv = Television(defaults: store, dial: dial, makeLink: { _, _ in (await links.take(), "stub") },
                            makeSearch: { fatalError() }, savedRemote: saved)
        tv.sceneChanged(.active)
        try await wait { tv.adbReady && credential.dial != nil }
        tv.stopManually()
        tv.submit(.connect, quick: true)
        try await wait { tv.deferredADB && !tv.busy }
        precondition(tv.connected && tv.canSend(.wake) && tv.canSend(.right))
        tv.submit(.right)
        try await wait { !tv.busy }
        let unused = await second.timeouts
        precondition(unused.isEmpty && !tv.adbReady && StatusAndKeys.drain() == ["action=dpad_right"])
        tv.submit(.wake)
        tv.submit(.wake)
        try await wait { !tv.busy }
        let sent = await second.commands
        precondition(tv.adbReady && sent == ["getprop ro.product.model", RemoteAction.wake.keyCommand!])
        tv.stopManually()

        let lateLink = StubLink()
        await lateLink.blockModel(true)
        let late = Television(defaults: store, dial: dial, makeLink: { _, _ in (lateLink, "stub") },
                              makeSearch: { fatalError() }, savedRemote: saved)
        late.sceneChanged(.active)
        try await wait { late.deferredADB && !late.busy }
        late.submit(.wake)
        try await wait { !late.busy }
        precondition(late.restoringADB && late.canSend(.right) && !late.canSend(.wake))
        await lateLink.blockModel(false)
        try await wait { late.adbReady }
        let lateCommands = await lateLink.commands
        precondition(lateCommands == ["getprop ro.product.model"])
        late.stopManually()

        let readLink = StubLink()
        await readLink.blockModel(true)
        let read = Television(defaults: store, dial: dial, makeLink: { _, _ in (readLink, "stub") },
                              makeSearch: { fatalError() }, savedRemote: saved)
        read.sceneChanged(.active)
        try await wait { read.deferredADB && !read.busy }
        read.submit(.app)
        try await Task.sleep(for: .milliseconds(900))
        await readLink.blockModel(false)
        try await wait { !read.busy }
        precondition(read.adbReady && read.current == "example")
        read.stopManually()

        let wrong = StubLink(model: "other")
        let other = Television(defaults: store, dial: dial, makeLink: { _, _ in (wrong, "stub") },
                               makeSearch: { fatalError() }, savedRemote: saved)
        other.sceneChanged(.active)
        try await wait { other.deferredADB && !other.busy }
        other.submit(.wake)
        try await wait { other.failed }
        let wrongCommands = await wrong.commands
        precondition(wrongCommands == ["getprop ro.product.model"] && !other.connected)

        let onlyHTTPS = Television(defaults: store, dial: dial, makeLink: { _, _ in fatalError() },
                                   makeSearch: { fatalError() }, savedRemote: saved)
        onlyHTTPS.sceneChanged(.active)
        try await wait { onlyHTTPS.deferredADB && !onlyHTTPS.busy }
        onlyHTTPS.sceneChanged(.background)
        precondition(!onlyHTTPS.connected && !onlyHTTPS.deferredADB)
        onlyHTTPS.sceneChanged(.active)
        try await wait { onlyHTTPS.deferredADB && !onlyHTTPS.busy }
        onlyHTTPS.submit(.left)
        onlyHTTPS.submit(.right)
        try await wait { !onlyHTTPS.busy }
        precondition(!onlyHTTPS.connected && onlyHTTPS.failed && StatusAndKeys.drain() == ["action=dpad_left"])

        dial.lookup = { _, _ in throw DIALIdentity.Failure.mismatch }
        let conflict = Television(defaults: store, dial: dial, makeLink: { _, _ in fatalError() },
                                  makeSearch: { fatalError() }, savedRemote: saved)
        conflict.sceneChanged(.active)
        try await wait { conflict.failed }
        precondition(!conflict.connected && !conflict.canSend(.right))
        dial.lookup = { _, _ in
            // Simulate a read that cannot be cancelled immediately.
            try await Task.detached { try await Task.sleep(for: .seconds(2)) }.value
        }
        let slow = Television(defaults: store, dial: dial, makeLink: { _, _ in (StubLink(), "stub") },
                              makeSearch: { fatalError() }, savedRemote: saved)
        let start = ContinuousClock.now
        slow.sceneChanged(.active)
        try await wait { slow.adbReady }
        precondition(start.duration(to: .now) < .seconds(1))
        precondition(!slow.deferredADB)
        slow.stopManually()
        let cancelled = Television(defaults: store, dial: dial, makeLink: { _, _ in fatalError() },
                                   makeSearch: { fatalError() }, savedRemote: saved)
        cancelled.sceneChanged(.active)
        try await Task.sleep(for: .milliseconds(30))
        cancelled.stopManually()
        try await Task.sleep(for: .milliseconds(220))
        precondition(!cancelled.connected && !cancelled.busy)
    }

    static func routing(_ store: UserDefaults) async throws {
        let keys: [RemoteAction] = [.up, .down, .left, .right, .select, .back, .home, .menu,
                                    .volumeUp, .volumeDown, .mute, .playPause, .rewind, .fastForward]
        let actions = keys + TVApp.allCases.map(RemoteAction.launch)
        precondition(actions.filter(Television.validHTTPSAction).count == 22)
        for action in actions + [.wake, .sleep, .stop, .volume(1), .guide, .app, .channelUp] {
            precondition(Television.validHTTPSAction(action) == (action.httpsCommand != nil))
        }
        let first = StubLink()
        let second = StubLink()
        let links = Links([first, second])
        await first.blockModel(true)
        await second.blockModel(true)
        let tv = Television(defaults: store, makeLink: { _, _ in (await links.take(), "stub") },
                            makeSearch: { fatalError() }, savedRemote: remote)
        tv.sceneChanged(.active)
        try await wait { tv.httpsActive }
        precondition(!tv.connected && !tv.canSend(.right))
        tv.submit(.right)
        await first.blockModel(false)
        try await wait { tv.connected }
        precondition(StatusAndKeys.drain().isEmpty)
        await first.close()
        tv.submit(.right)
        try await wait { !tv.busy }
        precondition(StatusAndKeys.drain() == ["action=dpad_right"])
        // ADB-only request discovers the dead link. It must never be replayed.
        tv.submit(.app)
        try await wait { tv.restoringADB }
        precondition(!tv.adbReady && !tv.canSend(.wake) && tv.canSend(.right))
        tv.submit(.right)
        try await wait { !tv.busy }
        precondition(StatusAndKeys.drain() == ["action=dpad_right"])
        await second.blockModel(false)
        try await wait { tv.adbReady && !tv.restoringADB }
        precondition(tv.canSend(.wake) && tv.httpsActive)
        tv.submit(.left)
        tv.submit(.right)
        try await wait { !tv.busy }
        precondition(tv.message.contains("送達不明") && tv.adbReady && !tv.httpsActive)
        try await wait { tv.httpsActive }
        precondition(StatusAndKeys.drain() == ["action=dpad_left"])
        let before = await first.commands
        let after = await second.commands
        precondition(before == ["getprop ro.product.model"] && before == after)
        tv.stopManually()

        let changed = Television(defaults: store, makeLink: { _, _ in (StubLink(), "stub") },
                                 makeSearch: { fatalError() }, savedRemote: { _ in throw HTTPSFailure.certificate })
        changed.sceneChanged(.active)
        try await wait { changed.adbReady && !changed.restoringHTTPS }
        precondition(changed.identityConflict && !changed.canSend(.right) && !changed.canSend(.wake))
        changed.stopManually()

        // A new connection must verify its own model, even with valid HTTPS.
        let bad = StubLink(model: "other")
        let good = StubLink()
        let reattach = Links([good, bad])
        let swap = Television(defaults: store, makeLink: { _, _ in (await reattach.take(), "stub") },
                              makeSearch: { fatalError() }, savedRemote: remote)
        swap.sceneChanged(.active)
        try await wait { swap.adbReady && swap.httpsActive }
        await good.close()
        swap.submit(.app)
        try await wait { swap.failed }
        precondition(!swap.connected && !swap.httpsActive && !swap.canSend(.right))

        let dead = StubLink()
        let paused = Television(defaults: store, makeLink: { _, _ in (dead, "stub") },
                                makeSearch: { fatalError() }, savedRemote: remote)
        paused.sceneChanged(.active)
        try await wait { paused.adbReady && paused.httpsActive }
        paused.automatic = false
        await dead.close()
        paused.submit(.app)
        try await wait { !paused.adbReady }
        precondition(!paused.restoringADB && paused.canSend(.right))
        paused.sceneChanged(.background)
        paused.sceneChanged(.active)
        precondition(!paused.connected && !paused.canSend(.right))
        paused.automatic = true
    }

    static func wait(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !predicate() {
            precondition(ContinuousClock.now < deadline, "connection state timed out")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func main() async throws {
        let name = "TviaTests-" + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let last = "192.168.1.10"
        let moved = TVCandidate(name: "test", host: "192.168.1.11")
        let previous = TVCandidate(name: "test", host: last)
        let search = StubSearch()
        let link = StubLink()
        let historyKey = "verifiedTVAddresses"
        store.set([last, "192.168.1.20"], forKey: historyKey)
        try await dialTests(store)
        try await routing(store)
        let tv = Television(defaults: store, makeLink: { host, _ in
            precondition(host == last)
            return (link, "stub")
        }, makeSearch: { search }, savedRemote: { host in
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [SlowStatus.self]
            return HTTPSRemote(host: host, saved: .init(token: "test", certificate: Data(count: 32)), configuration: config)
        })
        tv.sceneChanged(.active)
        precondition(tv.busy && !tv.canSend(.right))
        tv.submit(.right)
        try await wait { tv.connected && tv.restoringHTTPS && tv.httpsSaved }
        precondition(search.count == 0 && tv.canSend(.right))
        tv.submit(.right)
        try await wait { !tv.busy }
        let commands = await link.commands
        precondition(commands == ["getprop ro.product.model", RemoteAction.right.keyCommand!])
        tv.sceneChanged(.background)
        precondition(!tv.restoringHTTPS && !tv.canSend(.right))
        tv.sceneChanged(.active)
        try await wait { tv.restoringHTTPS }
        let attempts = await link.timeouts
        precondition(attempts == [2])
        // An explicit wake supersedes an in-flight status check. Its delayed
        // recovery must not inherit a permanently busy HTTPS state.
        tv.submit(.wake)
        try await wait { !tv.busy }
        precondition(!tv.restoringHTTPS && tv.canSend(.right))
        try await wait { tv.restoringHTTPS }
        tv.stopManually()
        tv.sceneChanged(.background)
        tv.sceneChanged(.active)
        precondition(!tv.connected && !tv.busy && !tv.searching && !tv.restoringHTTPS)

        let offline = StubLink(reachable: false)
        let next = StubLink()
        store.set(previous.serviceID, forKey: "verifiedBonjourID")
        let fallback = Television(defaults: store, makeLink: { host, _ in
            precondition([last, moved.host].contains(host))
            return (host == last ? offline : next, "stub")
        }, makeSearch: { search }, savedRemote: { _ in nil })
        fallback.sceneChanged(.active)
        try await wait { fallback.searching }
        search.finish?([previous], false)
        precondition(!fallback.busy && fallback.failed && search.count == 1)
        fallback.submit(.connect, quick: true)
        try await wait { fallback.searching }
        search.finish?([moved], false)
        try await wait { fallback.connected }
        precondition(fallback.history.first == moved.host)
        let movedAttempts = await next.timeouts
        precondition(movedAttempts == [2])
        fallback.stopManually()

        let wrong = StubLink(model: "other")
        let mismatch = Television(defaults: store, makeLink: { _, _ in (wrong, "stub") },
                                  makeSearch: { search }, savedRemote: remote)
        mismatch.sceneChanged(.active)
        try await wait { mismatch.failed }
        precondition(!mismatch.connected && !mismatch.searching && !mismatch.canSend(.right))
        store.removeObject(forKey: historyKey)
        store.removeObject(forKey: "verifiedBonjourID")
        let initial = Television(defaults: store, makeLink: { _, _ in fatalError() },
                                 makeSearch: { search }, savedRemote: { _ in fatalError() })
        initial.automatic = false
        initial.sceneChanged(.active)
        precondition(!initial.searching && !initial.busy)
        initial.automatic = true
        initial.sceneChanged(.background)
        initial.sceneChanged(.active)
        precondition(initial.searching)
        search.finish?([previous, moved], false)
        precondition(!initial.busy && initial.candidates.count == 2)
        initial.discover(auto: true)
        search.finish?([previous], true)
        precondition(!initial.busy && !initial.searching)
        for scenario in Scenario.allCases {
            let passed = try await Lab.test(scenario)
            precondition(passed)
        }
        print("Connection tests and 7 diagnostics passed")
    }
}
