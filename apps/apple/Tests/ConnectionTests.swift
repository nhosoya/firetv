import Foundation
import SwiftUI

private actor StubLink: TVLink {
    let reachable: Bool
    let model: String
    var commands = [String]()
    var timeouts = [TimeInterval]()
    var closed = false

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
        if command == "getprop ro.product.model" { return Data(model.utf8) }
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

@main @MainActor struct ConnectionTests {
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
                                  makeSearch: { search }, savedRemote: { _ in fatalError() })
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
