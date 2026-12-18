import SwiftUI
import FireTVCore
import SwiftADB
import Network
import CryptoKit
import Security

#if !CONNECTION_TESTS
@main
#endif
struct Tvia: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                Control().tabItem { Label("テレビ",systemImage:"tv") }
                Dashboard().tabItem { Label("自己診断",systemImage:"checkmark.seal") }
            }
            .preferredColorScheme(.dark)
            #if os(macOS)
            .frame(minWidth: 360, idealWidth: 410, minHeight: 530, idealHeight: 780)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 410, height: 780)
        .windowResizability(.contentSize)
        #endif
    }
}

struct Dashboard: View {
    @State private var results = [String:Bool]()
    @State private var busy = false
    @State private var iteration = 0
    let accent = Color(red:0.27,green:0.90,blue:0.74)
    var body: some View {
        ZStack {
            Color(red:0.045,green:0.08,blue:0.13).ignoresSafeArea()
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    HStack {
                        Label("FireTV Core",systemImage:"tv").font(.title2.bold())
                        Spacer()
                        Text("模擬通信").font(.caption.bold()).foregroundStyle(accent)
                            .padding(.horizontal,12).padding(.vertical,6).background(accent.opacity(0.10),in:Capsule())
                    }
                    VStack(alignment:.leading,spacing:8) {
                        Text("SwiftUI  /  Go    接続テスト").font(.subheadline).foregroundStyle(.secondary)
                        Text("\(results.values.filter{$0}.count) / \(Scenario.allCases.count) 件成功")
                            .font(.system(size:36,weight:.semibold,design:.rounded)).monospacedDigit()
                        ProgressView(value:Double(results.count), total:Double(Scenario.allCases.count)).tint(accent)
                    }.padding(20).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:20))
                    VStack(spacing:0) {
                        ForEach(Scenario.allCases,id:\.rawValue) { mode in
                            HStack(spacing:12) {
                                let pass = results[mode.rawValue]
                                Image(systemName: pass == nil ? "circle" : pass == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(pass == nil ? .gray : pass == true ? accent : .orange)
                                Text(mode.rawValue).font(.system(size:15,weight:.medium))
                                Spacer()
                            }.padding(.vertical,13)
                            Divider()
                        }
                    }
                    Button {iteration += 1} label: {
                        Text(busy ? "検証中…" : "もう一度実行").font(.headline).frame(maxWidth:.infinity).padding(.vertical,13)
                            .background(accent,in:RoundedRectangle(cornerRadius:13)).foregroundStyle(.black)
                    }.buttonStyle(.plain).disabled(busy)
                    Text("合成データのみ使用。テレビへの接続はありません。").font(.caption).foregroundStyle(.secondary)
                }.padding(22).frame(maxWidth:510)
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width:475,height:720)
        #endif
        .task(id:iteration) { await runTests() }
    }
    @MainActor private func runTests() async {
        busy = true
        defer {busy = false}
        results.removeAll()
        for mode in Scenario.allCases {
            if Task.isCancelled {return}
            results[mode.rawValue] = (try? await Lab.test(mode)) ?? false
        }
        if let bytes = try? JSONEncoder().encode(results) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("CoreLab-results.json")
            try? bytes.write(to:url,options:.atomic)
        }
    }
}

enum LinkError: LocalizedError {
    case identity, address, model, dialMismatch, command, timeout, connection, observation, rejected, volume, expired
    var errorDescription: String? {
        switch self {
        case .expired: "番組が終了したため、選局を中止しました"
        case .identity: "接続鍵を利用できません。端末のロックを解除してから再度お試しください"
        case .volume: "音量を取得できません。テレビの音量表示を確認してください"
        case .rejected: "テレビがキー操作を拒否しました。再送せず切断しました"
        case .observation: "キーは送信済みです。画面の変化を確認できず切断しました"
        case .address: "テレビのプライベートIPv4アドレスを確認してください"
        case .dialMismatch: "登録済みテレビの識別情報が一致しません。接続先を確認してください"
        case .model: "対象のテレビと機種が一致しません"
        case .command: "操作結果を確認できませんでした。自動再送はしません"
        case .timeout: "接続または応答がタイムアウトしました"
        case .connection: "テレビと接続できません。ネットワークと接続許可を確認してください"
        }
    }
}

struct StreamVolume: Decodable, Equatable {
    let current, min, max: Int
    let muted: Bool?
    var range: ClosedRange<Int> { min...max }
}

// Decode the extra field here so the shared diagnostic decoder stays unchanged.
private struct VolumeEnvelope: Decodable {
    struct Result: Decodable {
        struct Step: Decodable { let volume: StreamVolume? }
        let steps: [Step]
    }
    let result: Result
}

// Store the private SecKey itself. No export to UserDefaults, files, or iCloud.
private enum RemoteIdentity {
    private static let tag = Data("com.nhosoya.tvia.adb.identity.v1".utf8)
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassKey,
         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
         kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
         kSecAttrApplicationTag as String: tag]
    }

    static func loadOrCreate() throws -> KeyPair {
        var request = query
        request[kSecReturnRef as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        let key: SecKey
        if status == errSecSuccess, let result, CFGetTypeID(result) == SecKeyGetTypeID() {
            key = result as! SecKey
        } else if status == errSecItemNotFound {
            let attributes: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                kSecAttrKeySizeInBits as String: 2048,
                kSecPrivateKeyAttrs as String: [
                    kSecAttrApplicationTag as String: tag,
                    kSecAttrIsPermanent as String: true,
                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                ] as [String: Any]
            ]
            guard let created = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
                throw LinkError.identity
            }
            key = created
        } else {
            // A locked or unavailable keychain is not a reason to change identity.
            throw LinkError.identity
        }
        guard let pub = SecKeyCopyPublicKey(key) else { throw LinkError.identity }
        return KeyPair(privateKey: key, publicKey: pub)
    }

    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LinkError.identity }
    }
}

func privateIPv4(_ host: String) -> Bool {
    guard let address = IPv4Address(host) else { return false }
    let octets = Array(address.rawValue)
    return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
        (octets[0] == 192 && octets[1] == 168)
}

struct TVCandidate: Hashable {
    let name: String
    let host: String
    var serviceID: Data { Data(SHA256.hash(data: Data(name.utf8))) }

    // A changed address is acceptable only for the service previously selected.
    static func automatic(_ candidates: [Self], savedID: Data?, previous: String?) -> Self? {
        let matches = candidates.filter {
            guard privateIPv4($0.host) else { return false }
            if let savedID { return $0.serviceID == savedID }
            if let previous { return $0.host == previous }
            return true
        }
        return matches.count == 1 ? matches.first : nil
    }
}

@MainActor protocol TVSearch: AnyObject {
    func start(_ finish: @escaping ([TVCandidate], Bool) -> Void)
    func cancel()
}

@MainActor private final class FireTVSearch: NSObject, TVSearch, @preconcurrency NetServiceBrowserDelegate,
                                          NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var timeout: Task<Void, Never>?
    private var completion: (([TVCandidate], Bool) -> Void)?

    func start(_ finish: @escaping ([TVCandidate], Bool) -> Void) {
        completion = finish
        browser.delegate = self
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.complete()
        }
        browser.searchForServices(ofType: "_amzn-wplay._tcp.", inDomain: "local.")
    }

    func cancel() {
        completion = nil
        timeout?.cancel()
        browser.delegate = nil
        browser.stop()
        for service in services {
            service.delegate = nil
            service.stop()
        }
        services.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard completion != nil, !services.contains(service) else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 2)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        service.stop()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        complete(failed: true)
    }

    private func complete(failed: Bool = false) {
        guard let finish = completion else { return }
        var found = Set<TVCandidate>()
        var unresolved = failed
        for service in services {
            let hosts = (service.addresses ?? []).compactMap { data -> String? in
                guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
                var socket = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
                guard socket.sin_family == AF_INET else { return nil }
                let host = withUnsafeBytes(of: &socket.sin_addr) { $0.map(String.init).joined(separator: ".") }
                guard privateIPv4(host) else { return nil }
                return host
            }
            if hosts.isEmpty { unresolved = true }
            for host in hosts { found.insert(TVCandidate(name: service.name, host: host)) }
        }
        cancel()
        finish(found.sorted { $0.host < $1.host }, unresolved)
    }
}

protocol TVLink: Actor {
    func connect(timeout: TimeInterval, throwOnUnauthorised: Bool, useTls: Bool) async throws -> Bool
    func isConnectionEstablished() -> Bool
    func isConnected() -> Bool
    func read(_ command: String) async throws -> Data
    func close() async
}

extension AdbConnection: TVLink {
    func read(_ command: String) async throws -> Data {
        let stream = try await open(destination:"exec:"+command)
        var data = Data()
        do {
            while true {
                let chunk = try await stream.read()
                if chunk.isEmpty {break}
                guard data.count + chunk.count <= 4*1024*1024 else {throw LinkError.command}
                data.append(chunk)
            }
        } catch ADBError.streamClosed {}
        guard isConnectionEstablished() else {throw LinkError.connection}
        return data
    }
}

@MainActor final class Television: ObservableObject {
    #if os(macOS)
    private nonisolated static let deviceName = "Tvia-Mac"
    #else
    private nonisolated static let deviceName = "Tvia-iPhone"
    #endif

    @Published var host: String

    @Published private(set) var history: [String]
    private let defaults: UserDefaults?
    private static let historyKey = "verifiedTVAddresses"

    typealias LinkFactory = @Sendable (String, Bool) async throws -> (any TVLink, String)
    private let makeLink: LinkFactory
    private let makeSearch: () -> any TVSearch
    private let dial: DIALIdentity?
    private var enrollment: Task<Void, Never>?
    private var fastCheck: Task<DIALIdentity.Decision, Error>?
    @Published private(set) var deferredADB = false
    @Published private(set) var dialNote = ""
    private var refreshLocation = false
    private let savedRemote: (String) throws -> HTTPSRemote?

    // Key generation and Keychain access must not delay the first frame.
    private nonisolated static func openLink(host: String, test: Bool) async throws -> (any TVLink, String) {
        let pair = try test ? KeyPair.generate() : RemoteIdentity.loadOrCreate()
        let pub = try AndroidPubkey.encode(publicKey: pair.publicKey)
        let fingerprint = Insecure.MD5.hash(data: pub).map { String(format: "%02X", $0) }.joined(separator: ":")
        let client = AdbConnection(host: host, port: 5555, keyPair: pair, api: 30, deviceName: deviceName)
        return (client, fingerprint)
    }

    init(host: String? = nil, defaults: UserDefaults? = nil,
         dial: DIALIdentity? = nil,
         makeLink: @escaping LinkFactory = Television.openLink,
         makeSearch: @escaping () -> any TVSearch = { FireTVSearch() },
         savedRemote: @escaping (String) throws -> HTTPSRemote? = { host in
             try RemoteKeychain.load(host).map { HTTPSRemote(host: host, saved: $0) }
         }) {
        self.dial = dial
        self.makeLink = makeLink
        self.makeSearch = makeSearch
        self.savedRemote = savedRemote
        // Explicit hosts (including previews and tests) never touch real preferences.
        let store = defaults ?? (host == nil ? UserDefaults.standard : nil)
        let saved = store?.stringArray(forKey: Self.historyKey) ?? []
        self.defaults = store
        self.history = saved
        self.automatic = store?.object(forKey: "autoConnect") as? Bool ?? true
        self.host = host ?? ProcessInfo.processInfo.environment["FIRETV_HOST"] ?? saved.first ?? ""
    }

    @Published private(set) var searching = false
    @Published private(set) var candidates = [TVCandidate]()
    @Published var automatic = true {
        didSet {
            defaults?.set(automatic, forKey: "autoConnect")
            if !automatic {
                if quickConnect { stopManually() }
                stopSearch()
            } else {
                paused = false
            }
        }
    }
    private var paused = false
    @Published private var lastPhase: ScenePhase?
    private var active: Bool { lastPhase == .active }
    private var search: (any TVSearch)?

    func stopSearch() {
        search?.cancel()
        search = nil
        if searching { message = "検索を中止しました" }
        searching = false
    }

    func discover(auto: Bool, excluding failedHost: String? = nil) {
        guard !searching, !busy, !connected, active, defaults != nil else { return }
        let finder = makeSearch()
        search = finder
        candidates = []
        searching = true
        failed = false
        message = failedHost == nil ? "同じネットワークのFire TVを検索中…" : "前回のIPに接続できません。テレビを探しています"
        finder.start { [weak self, weak finder] results, incomplete in
            guard let finder, self?.search === finder else { return }
            self?.finishSearch(results, incomplete: incomplete, auto: auto, excluding: failedHost)
        }
    }

    private func finishSearch(_ results: [TVCandidate], incomplete: Bool, auto: Bool, excluding failedHost: String?) {
        guard searching, active, !busy, !connected else { return }
        searching = false
        search = nil
        candidates = results
        let savedID = defaults?.data(forKey: "verifiedBonjourID")
        if auto, automatic, !paused, !incomplete {
            if let match = TVCandidate.automatic(results, savedID: savedID, previous: history.first),
               match.host != failedHost {
                host = match.host
                submit(.connect, quick: failedHost != nil)
                return
            }
        }
        if failedHost != nil {
            failed = true
        }
        if !results.isEmpty {
            message = "接続するテレビを選んでください"
        } else if incomplete {
            message = "検索できません。ローカルネットワークの許可を確認してください"
        } else {
            message = "見つかりませんでした。履歴またはIPアドレスで接続できます"
        }
    }

    func choose(_ candidate: TVCandidate) {
        guard !busy, !connected, candidates.contains(candidate) else { return }
        host = candidate.host
        submit(.connect)
    }

    func sceneChanged(_ phase: ScenePhase) {
        foreground = phase == .active
        if !foreground { directionHold?.end() }
        // Ignore transient inactive phases such as Control Center.
        guard phase != .inactive, phase != lastPhase else { return }
        lastPhase = phase
        if phase == .background {
            cancelEnrollment()
            checkingResume = connected
            cancelRecovery()
            cancelADBRestore()
            stopSearch()
            candidates = []
            if waitingForPIN { cancelPIN() }
            if pendingKey != nil || failed { paused = true }
            if busy || (connected && !adbReady) {
                // Cancel outstanding work and discard queued taps before suspension.
                disconnect()
            } else {
                // Invalidate a pending resume check without closing the idle socket.
                generation += 1
            }
            return
        }
        guard active else { return }
        if connected, let client = link {
            let ticket = generation
            Task {
                // A local ADB socket can outlive the independent HTTPS service.
                let ready = await client.isConnected()
                let established = await client.isConnectionEstablished()
                guard ticket == generation, active else { return }
                checkingResume = false
                guard !busy else { return }
                if !ready || !established {
                    disconnect()
                    startAutomaticConnection()
                } else {
                    reconnectHTTPS()
                }
            }
            return
        }
        startAutomaticConnection()
    }

    private func startAutomaticConnection() {
        let environment = ProcessInfo.processInfo.environment
        if environment["FIRETV_TEST"] != nil {
            if environment["FIRETV_HOST"] != nil { Task { await startIfRequested() } }
            return
        }
        #if !targetEnvironment(simulator)
        guard defaults != nil, automatic, !paused, !failed, environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
              environment["XCTestConfigurationFilePath"] == nil else { return }
        guard !connected, !busy, !searching else { return }
        if let configured = environment["FIRETV_HOST"] {
            host = configured
            submit(.connect)
        } else if let last = history.first, privateIPv4(last) {
            host = last
            submit(.connect, quick: true)
        } else {
            discover(auto: true)
        }
        #endif
    }

    func stopManually() {
        paused = true
        stopSearch()
        disconnect()
    }

    func clearHistory() {
        guard !busy, !connected else { return }
        stopSearch()
        candidates = []
        paused = true
        history = []
        host = ""
        defaults?.removeObject(forKey: "verifiedBonjourID")
        defaults?.removeObject(forKey: Self.historyKey)
    }

    private func rememberHost() {
        guard let defaults else { return }
        let matches = candidates.filter { $0.host == host }
        if matches.count == 1 {
            defaults.set(matches[0].serviceID, forKey: "verifiedBonjourID")
        } else if history.first != host {
            defaults.removeObject(forKey: "verifiedBonjourID")
        }
        candidates = []
        history = [host] + history.filter { $0 != host }.prefix(4)
        defaults.set(history, forKey: Self.historyKey)
    }

    @Published private(set) var httpsActive = false
    @Published private(set) var httpsSaved = false
    @Published private(set) var httpsNote = ""
    @Published var waitingForPIN = false
    private var remote: HTTPSRemote?
    private var foreground = false
    private var nextServiceStart = ContinuousClock.now
    @Published private(set) var restoringHTTPS = false
    private var quickConnect = false
    var needsApproval: Bool { !quickConnect && !fingerprint.isEmpty }
    private var recoveryTask: Task<Void, Never>?
    private var nextHTTPSKey = ContinuousClock.now

    private func cancelEnrollment() {
        enrollment?.cancel()
        enrollment = nil
    }

    // Bootstrap only after both ADB model verification and pinned HTTPS
    // authentication, and only for the current peer. Never replace a changed UDN.
    private func learnDIALIfNeeded() {
        guard let dial, foreground, adbReady, httpsActive, !identityConflict, verifiedHost == host,
              let candidate = remote, let credential = candidate.credential,
              enrollment == nil else { return }
        guard credential.dial == nil || refreshLocation else {
            dialNote = "DIAL登録済み"
            return
        }
        let address = host
        let ticket = generation
        dialNote = "DIAL通知を待っています"
        enrollment = Task {
            defer { if !Task.isCancelled { enrollment = nil } }
            do {
                let binding = try await dial.learn(address)
                guard !Task.isCancelled, ticket == generation, foreground, adbReady, httpsActive,
                      remote === candidate, host == address, let client = link,
                      await client.isConnectionEstablished(), !Task.isCancelled, ticket == generation,
                      foreground, remote === candidate, host == address else { return }
                if let old = credential.dial, old.digest != binding.digest { throw DIALIdentity.Failure.mismatch }
                try dial.persist(address, credential, binding)
                refreshLocation = false
                dialNote = "DIAL登録済み"
                if ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                    print("Tvia DIAL enrolled")
                    fflush(nil)
                }
            } catch {
                guard ticket == generation, !Task.isCancelled else { return }
                if case DIALIdentity.Failure.mismatch = error {
                    disconnect(.dialMismatch)
                } else {
                    dialNote = "DIAL未確認・ADBを使用"
                }
            }
        }
    }

    // A cached description is only a hint. Revalidate both credentials and
    // the exact model / per-device identifier before admitting any command.
    private func verifiedRemote(_ address: String, ticket: Int) async throws -> Bool {
        guard let dial, let candidate = try? savedRemote(address) else { return false }
        defer { if remote !== candidate { candidate.close() } }
        guard let binding = candidate.credential?.dial else { return false }
        guard candidate.host == address else { throw LinkError.dialMismatch }
        let task = Task {
            try await dial.authenticate(address, binding: binding, remote: candidate)
        }
        fastCheck = task
        defer { if ticket == generation { fastCheck = nil } }
        let result = try await task.value
        guard ticket == generation, host == address, active else { throw CancellationError() }
        guard result == .verified else {
            refreshLocation = result == .refreshLocation
            return false
        }
        remote = candidate
        httpsSaved = true
        verifiedHost = address
        deferredADB = true
        dialNote = "DIAL・HTTPS 照合済み"
        httpsActive = true
        quickConnect = false
        message = "接続しました"
        return true
    }

    private func closeHTTPS() {
        cancelEnrollment()
        dialNote = ""
        remote?.close()
        remote = nil
        httpsActive = false
        waitingForPIN = false
    }

    private func httpsError(_ error: Error) -> String {
        switch error {
        case HTTPSFailure.certificate: "証明書が変わりました。テレビを確認してください"
        case let url as URLError where url.code == .cannotConnectToHost: "HTTPSへの接続を確立できません"
        case let url as URLError where url.code == .timedOut: "HTTPS接続がタイムアウトしました"
        case let url as URLError where url.code == .networkConnectionLost: "HTTPS通信が中断しました"
        case HTTPSFailure.invalidResponse: "HTTPSの応答を確認できません"
        case HTTPSFailure.keychain: "キーチェーンを開けません"
        case HTTPSFailure.rejected: "HTTPS認証が拒否されました。再登録してください"
        default: "HTTPSに接続できません"
        }
    }

    private func cancelRecovery() {
        recoveryTask?.cancel()
        recoveryTask = nil
        if restoringHTTPS {
            restoringHTTPS = false
            closeHTTPS()
        }
    }

    private func restoreHTTPS(_ ticket: Int, allowStart: Bool = true, retryLater: Bool = true) async {
        guard defaults != nil, ticket == generation, !Task.isCancelled else { return }
        closeHTTPS()
        httpsNote = ""
        httpsSaved = false
        do {
            guard let candidate = try savedRemote(host) else { return }
            guard candidate.host == host else { throw HTTPSFailure.certificate }
            httpsSaved = true
            remote = candidate
            try await HTTPSRecovery.restore(
                current: { ticket == self.generation && self.remote === candidate },
                check: { try await candidate.check() },
                mayStart: {
                    guard allowStart, self.foreground, !self.busy, self.adbReady, let client = self.link,
                          ContinuousClock.now >= self.nextServiceStart,
                          let power = try? await client.read("dumpsys power | grep mWakefulness=") else { return false }
                    return self.foreground && !self.busy && HTTPSRecovery.awake(power)
                },
                start: {
                    self.nextServiceStart = .now + .seconds(60)
                    try await candidate.startService()
                }
            )
            identityConflict = false
            httpsActive = true
            learnDIALIfNeeded()
        } catch {
            guard ticket == generation, !Task.isCancelled else { return }
            closeHTTPS()
            httpsNote = httpsError(error)
            if case HTTPSFailure.certificate = error {
                identityConflict = true
                message = httpsNote
            }
            if retryLater && HTTPSRecovery.transient(error) {
                // Hand over to the delayed task without cancelling our own completion.
                recoveryTask = nil
                scheduleRecovery(after: .seconds(10), lastAttempt: true)
            }
        }
    }

    // Connection maintenance never owns the command queue or its watchdog.
    func reconnectHTTPS(preserveWarning: Bool = false, lastAttempt: Bool = false) {
        guard adbReady, foreground, !busy, !waitingForPIN, !restoringHTTPS else { return }
        startHTTPSCheck(preserveWarning: preserveWarning, lastAttempt: lastAttempt)
    }

    // A successful status check authenticates the endpoint, not the TV model.
    // This recovery path always requires ADB verification before controls unlock.
    private func startHTTPSCheck(preserveWarning: Bool = false, lastAttempt: Bool = false) {
        let ticket = generation
        recoveryTask?.cancel()
        let started = ContinuousClock.now
        let previousMessage = message
        restoringHTTPS = true
        closeHTTPS()
        recoveryTask = Task {
            guard ticket == generation, !Task.isCancelled else { return }
            // Bound status recovery independently of the foreground command deadline.
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard ticket == generation, restoringHTTPS else { return }
                cancelRecovery()
                httpsNote = "HTTPS接続がタイムアウトしました"
            }
            defer { timeout.cancel() }
            await restoreHTTPS(ticket, retryLater: !lastAttempt)
            guard ticket == generation, !Task.isCancelled else { return }
            restoringHTTPS = false
            if httpsActive && ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                print("Tvia HTTPS ready: \(started.duration(to: .now))")
                fflush(nil)
            }
            if preserveWarning && message == previousMessage {
                message = httpsActive ? "HTTPS復旧。直前の操作は再送していません" : "直前の操作は送達不明。ADBを使用中"
            }
        }
    }

    private func scheduleRecovery(after delay: Duration, preserveWarning: Bool = false, lastAttempt: Bool = false) {
        cancelRecovery()
        let ticket = generation
        recoveryTask = Task {
            do { try await Task.sleep(for: delay) } catch { return }
            for _ in 0..<20 {
                guard ticket == generation, foreground, !httpsActive, httpsSaved, !waitingForPIN else { return }
                if !busy {
                    reconnectHTTPS(preserveWarning: preserveWarning, lastAttempt: lastAttempt)
                    return
                }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }

    func startHTTPSService() {
        guard adbReady, !identityConflict, !busy, !restoringHTTPS, defaults != nil, !httpsActive else { return }
        let ticket = generation
        busy = true
        recoveryTask?.cancel()
        closeHTTPS()
        let candidate = HTTPSRemote(host: host)
        remote = candidate
        Task {
            guard generation == ticket else { return }
            defer { if generation == ticket { busy = false } }
            do {
                nextServiceStart = .now + .seconds(60)
                try await candidate.startService()
                try await Task.sleep(for: .seconds(1))
                guard generation == ticket else { return }
                closeHTTPS()
                await restoreHTTPS(ticket, allowStart: false)
                guard generation == ticket else { return }
                message = httpsActive ? "HTTPSに接続しました" :
                    (httpsNote.isEmpty ? "接続メニューからHTTPSを登録してください" : httpsNote)
            } catch {
                guard generation == ticket else { return }
                closeHTTPS()
                message = "リモコンサービスを起動できません"
            }
        }
    }

    func registerHTTPS(pin: String? = nil) {
        guard adbReady, !busy, !restoringHTTPS, defaults != nil, !httpsActive else { return }
        let ticket = generation
        busy = true
        if pin == nil {
            recoveryTask?.cancel()
            closeHTTPS()
            remote = HTTPSRemote(host: host)
        }
        Task {
            guard generation == ticket else { return }
            guard let candidate = remote else { busy = false; return }
            defer { if generation == ticket { busy = false } }
            do {
                if let pin {
                    let saved = try await candidate.verify(pin)
                    guard generation == ticket else { return }
                    try RemoteKeychain.save(saved, for: candidate.host)
                    httpsSaved = true
                    identityConflict = false
                    httpsActive = true
                    httpsNote = ""
                    message = "HTTPSを登録しました"
                    learnDIALIfNeeded()
                } else {
                    message = "テレビにPINを表示しています"
                    try await candidate.displayPIN()
                    guard generation == ticket else { return }
                    waitingForPIN = true
                    message = "テレビのPINを入力してください"
                }
            } catch {
                guard generation == ticket else { return }
                closeHTTPS()
                httpsNote = httpsError(error)
                message = httpsNote
            }
        }
    }

    func cancelPIN() {
        closeHTTPS()
        message = "登録を中止しました"
    }

    func forgetHTTPS() {
        guard !busy, !restoringHTTPS, connected else { return }
        do {
            try RemoteKeychain.forget(host)
            recoveryTask?.cancel()
            closeHTTPS()
            httpsSaved = false
            httpsNote = ""
            if !adbReady || identityConflict { stopManually() }
            message = "この端末のHTTPS登録を解除しました"
        } catch { message = httpsError(error) }
    }

    func forgetIdentity() {
        guard !connected, !busy, defaults != nil else { return }
        do {
            try RemoteKeychain.forget()
            try RemoteIdentity.forget()
            automatic = false
            clearHistory()
            message = "この端末の接続鍵と履歴を削除しました"
        } catch {
            message = LinkError.identity.localizedDescription
        }
    }

    @Published var message = "同じWi-Fiのテレビに接続してください"
    @Published var fingerprint = ""
    @Published var current = ""
    @Published var focus = ""
    // Session authorization survives loss of one transport only while the
    // other is authenticated. Never restore it from preferences or Bonjour.
    @Published private var checkingResume = false
    @Published private var verifiedHost: String?
    @Published fileprivate(set) var adbReady = false
    var connected: Bool { adbReady || (httpsActive && verifiedHost == host) }
    @Published private(set) var identityConflict = false
    @Published private(set) var restoringADB = false
    private var adbRestoreTask: Task<Void, Never>?
    private var pendingADB: (any TVLink)?
    @Published var busy = false
    @Published var failed = false
    @Published var volume: StreamVolume?
    @Published private(set) var sendingDirections = false
    @Published private var directions: [(action: RemoteAction, expires: ContinuousClock.Instant)] = []
    private var directionHold: DirectionHold?
    @Published private(set) var heldDirection: RemoteAction?
    private struct HTTPSDeliveryFailure: Error { let action: RemoteAction }
    private var pendingKey: RemoteAction?
    private var link: (any TVLink)?
    private var generation = 0
    private var deadline: Task<Void,Never>?
    private var tapped = false

    func report(_ message: String) {
        self.message = message
        print("Tvia: \(message)")
        fflush(nil)
    }

    fileprivate static func unknownDelivery(_ key: RemoteAction) -> String {
        "「\(key.label)」の送達は不明です。再送せず切断しました。テレビ画面を確認してください。"
    }

    func disconnect(_ error: LinkError? = nil) {
        guard verifiedHost != nil || busy else { return }
        fastCheck?.cancel()
        fastCheck = nil
        dialNote = ""
        refreshLocation = false
        deferredADB = false
        generation += 1
        quickConnect = false
        cancelADBRestore()
        identityConflict = false
        cancelRecovery()
        httpsSaved = false
        httpsNote = ""
        volume = nil
        sendingDirections = false
        sendingHTTPS = false
        directions.removeAll()
        deadline?.cancel()
        if let old = link {Task {await old.close()}}
        directionHold?.end()
        directionHold = nil
        heldDirection = nil
        closeHTTPS()
        link = nil
        verifiedHost = nil
        checkingResume = false
        adbReady = false
        busy = false
        current = ""
        focus = ""
        fingerprint = ""
        failed = error != nil || pendingKey != nil
        if let pendingKey {
            report(Self.unknownDelivery(pendingKey))
        } else {
            report(error?.localizedDescription ?? "切断しました")
        }
        pendingKey = nil
    }

    private func cancelADBRestore() {
        adbRestoreTask?.cancel()
        adbRestoreTask = nil
        if let pendingADB { Task { await pendingADB.close() } }
        pendingADB = nil
        restoringADB = false
    }

    // Reattach only to the current host. Never enqueue or replay the failed key.
    func restoreADB(delay: Duration = .zero, finished: (() -> Void)? = nil) {
        guard foreground, connected, httpsActive, !adbReady, !restoringADB, verifiedHost == host, !identityConflict else { return }
        restoringADB = true
        let ticket = generation
        let address = host
        adbRestoreTask = Task {
            defer {
                if !Task.isCancelled && ticket == generation { cancelADBRestore() }
                finished?()
            }
            do {
                try await Task.sleep(for: delay)
                guard ticket == generation, foreground, address == host, !Task.isCancelled else { return }
                let started = ContinuousClock.now
                let (client, _) = try await makeLink(address, false)
                guard !Task.isCancelled, ticket == generation, foreground, host == address else {
                    await client.close()
                    return
                }
                pendingADB = client
                let timeout = Task {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if ticket == generation && pendingADB === client { cancelADBRestore() }
                }
                defer { timeout.cancel() }
                guard try await client.connect(timeout: 2, throwOnUnauthorised: true, useTls: false),
                      ticket == generation, !Task.isCancelled else { return }
                let data = try await client.read("getprop ro.product.model")
                guard ticket == generation, !Task.isCancelled, foreground, host == address else { return }
                guard Self.supported(data) else { disconnect(.model); return }
                pendingADB = nil
                link = client
                deferredADB = false
                adbReady = true
                if ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                    print("Tvia on-demand ADB ready: \(started.duration(to: .now))")
                    fflush(nil)
                }
            } catch {
                // Keep the authenticated HTTPS session usable. Retry only on request.
            }
        }
    }

    private static func supported(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "AFTTOR001"
    }

    private func loseADB() {
        cancelEnrollment()
        if let old = link { Task { await old.close() } }
        link = nil
        adbReady = false
        generation += 1
        deadline?.cancel()
        directions.removeAll()
        sendingDirections = false
        busy = false
        volume = nil
        current = ""
        focus = ""
        if let pendingKey {
            message = "「\(pendingKey.label)」の送達不明。再送しません。テレビ画面を確認してください"
        } else {
            message = "ADBが切断されました。HTTPSで操作できます"
        }
        pendingKey = nil
        if automatic && !paused { restoreADB(delay: .milliseconds(200)) }
    }

    private func fail(_ error: LinkError) {
        if adbReady && sendingHTTPS && error == .timeout {
            // Invalidate a late POST completion without tearing down verified ADB.
            generation += 1
            directionHold?.end()
            directionHold = nil
            heldDirection = nil
            directions.removeAll()
            sendingDirections = false
            sendingHTTPS = false
            closeHTTPS()
            busy = false
            message = pendingKey == nil ? "送信前にタイムアウトしました" : "送達不明。再送しません。テレビ画面を確認してください"
            pendingKey = nil
            scheduleRecovery(after: .milliseconds(300))
            return
        }
        if adbReady && httpsActive && !sendingHTTPS && (error == .connection || error == .timeout) {
            loseADB()
            return
        }
        let retry = quickConnect && host == history.first && automatic && !paused && foreground &&
            (error == .timeout || error == .connection)
        disconnect(error)
        if retry { discover(auto: true, excluding: host) }
    }

    func watchdog(seconds: Int) {
        deadline?.cancel()
        deadline = Task {
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            fail(.timeout)
        }
    }

    private func perform(_ step: RemoteAction, _ client: any TVLink, _ ticket: Int, observe: Bool = false) async throws -> Event.Result {
        var tokens = [step.rawValue]
        if observe && step != .app {
            tokens += [step == .home ? "wait:2" : "wait:0.5", "app", "focus"]
        }
        var bytes = Array(String(decoding:try JSONEncoder().encode(tokens),as:UTF8.self).utf8CString)
        var level = Array("none".utf8CString)
        let job = FTStart(&bytes,&level,20000)
        guard job != 0 else {throw LinkError.command}
        defer {FTRelease(job)}
        var volumeRead = false
        var powerRead = false
        var previous: Int32 = 0
        while ticket == generation {
            try Task.checkCancellation()
            guard let raw = FTPoll(job) else {try await Task.sleep(for:.milliseconds(10));continue}
            let data = Data(bytes:raw,count:strlen(raw))
            free(raw)
            let event = try JSONDecoder().decode(Event.self,from:data)
            if let result = event.result {
                if step.keyCommand != nil {
                    guard pendingKey == step else { throw LinkError.command }
                    switch result.steps?.first?.delivery {
                    case "sent":
                        pendingKey = nil
                        guard result.ok else { throw LinkError.observation }
                    case "rejected":
                        pendingKey = nil
                        throw LinkError.rejected
                    default:
                        throw LinkError.command
                    }
                }
                if case .volume = step {
                    guard result.ok,
                          let reading = try? JSONDecoder().decode(VolumeEnvelope.self, from: data).result.steps.first?.volume,
                          reading.min >= 0, reading.max >= reading.min else { throw LinkError.volume }
                    volume = reading
                }
                guard result.ok else {throw LinkError.command}
                return result
            }
            guard let serial = event.id, serial > previous, let args = event.args else {throw LinkError.command}
            previous = serial
            var answer: Data
            switch args {
            case ["get-state"]:
                guard await client.isConnectionEstablished() else {throw LinkError.connection}
                answer = Data("device".utf8)
            case ["shell", "dumpsys power"]:
                // The app query checks standby when no foreground window exists.
                guard step == .app, !powerRead else { throw LinkError.command }
                powerRead = true
                answer = try await client.read("dumpsys power | grep mWakefulness=")
            case ["shell", RemoteAction.volumeCommand + " --get"]:
                guard step == .volume(nil), !volumeRead else { throw LinkError.command }
                volumeRead = true
                answer = try await client.read(args[1])
            case ["shell", "dumpsys audio | sed -n '/^- STREAM_MUSIC:/,/^-/p'"]:
                guard case .volume = step, volumeRead || pendingKey == step else { throw LinkError.command }
                answer = try await client.read(args[1])
            case ["exec-out","uiautomator","dump","/dev/tty"]:
                guard observe else { throw LinkError.command }
                answer = try await client.read("uiautomator dump /dev/tty")
            case ["shell", "dumpsys window displays | grep 'mCurrentFocus=Window' || { dumpsys window | grep mCurrentFocus; dumpsys activity activities | grep mResumedActivity; true; }"]:
                guard observe || step == .app else { throw LinkError.command }
                answer = try await client.read(args[1])
            default:
                guard !identityConflict, pendingKey == nil, let command = step.keyCommand,
                      args == ["shell", command] else {
                    throw LinkError.command
                }
                if case .tune(let show) = step, !show.live(at: .now) { throw LinkError.expired }
                pendingKey = step
                answer = try await client.read(command)
            }
            guard ticket == generation else {throw CancellationError()}
            let accepted = answer.withUnsafeMutableBytes {FTReply(job,serial,$0.baseAddress,Int32($0.count))}
            guard accepted == 1 else {throw LinkError.command}
        }
        throw CancellationError()
    }

    func startIfRequested() async {
        guard active, !tapped, ProcessInfo.processInfo.environment["FIRETV_TEST"] == "navigation",
              let configured = ProcessInfo.processInfo.environment["FIRETV_HOST"] else { return }
        tapped = true
        guard canSend(.connect) else { return }
        host = configured
        busy = true
        await run(.connect, test: true)
    }

    func canSend(_ action: RemoteAction) -> Bool {
        guard lastPhase != .background, !checkingResume, connected == (action != .connect) else { return false }
        if action != .connect {
            guard verifiedHost == host || defaults == nil else { return false }
            guard !identityConflict, adbReady ||
                (httpsActive && (action.httpsCommand != nil || (deferredADB && !restoringADB))) else { return false }
        }
        return !busy || (sendingDirections && action.isDirection && directions.count < 4)
    }

    func beginHold(_ action: RemoteAction) -> DirectionHold? {
        guard active, httpsActive, action.isDirection, !busy, canSend(action) else { return nil }
        let hold = DirectionHold()
        directionHold = hold
        heldDirection = action
        submit(action)
        return hold
    }

    // Reserve the first tap synchronously so rapid taps cannot race to start two jobs.
    func submit(_ action: RemoteAction, quick: Bool = false) {
        guard canSend(action) else { return }
        if action == .connect {
            if quick && host == history.first { candidates = [] }
            quickConnect = quick
            failed = false
            stopSearch()
            paused = false
        }
        if case .tune(let show) = action, !show.live(at: .now) {
            message = LinkError.expired.localizedDescription
            return
        }
        if busy {
            directions.append((action, .now + .milliseconds(800)))
            return
        }
        busy = true
        sendingDirections = action.isDirection && directionHold == nil
        let ticket = generation
        Task {
            guard ticket == generation else { return }
            await run(action, test: false)
        }
    }

    static func validHTTPSAction(_ action: RemoteAction) -> Bool {
        guard action.httpsCommand != nil, let expected = action.keyCommand else { return false }
        var token = Array(action.rawValue.utf8CString)
        var request = Array(expected.utf8CString)
        return FTValidateHTTPS(&token, &request) == 1
    }

    private var sendingHTTPS = false

    private func sendHTTPS(_ action: RemoteAction, command: HTTPSRemote.Command,
                           remote: HTTPSRemote, ticket: Int) async throws {
        guard Self.validHTTPSAction(action) else {
            throw LinkError.command
        }
        sendingHTTPS = true
        defer { if generation == ticket { sendingHTTPS = false } }
        try await Task.sleep(until: nextHTTPSKey, clock: .continuous)
        guard generation == ticket, self.remote === remote, httpsActive, connected,
              !identityConflict, directionHold?.ended != true else { throw CancellationError() }
        pendingKey = action
        do {
            try await remote.send(command, hold: directionHold)
        } catch {
            guard generation == ticket else { throw CancellationError() }
            pendingKey = nil
            directions.removeAll()
            closeHTTPS()
            if case HTTPSFailure.certificate = error { identityConflict = true }
            httpsNote = httpsError(error)
            throw HTTPSDeliveryFailure(action: action)
        }
        guard generation == ticket else { throw CancellationError() }
        pendingKey = nil
        nextHTTPSKey = .now + .milliseconds(100)
    }

    private func sendKeys(_ first: RemoteAction, ticket: Int) async throws {
        var action = first
        current = ""
        focus = ""
        while ticket == generation {
            watchdog(seconds: 5)
            message = "「\(action.label)」を送信中…"
            guard !identityConflict else { throw LinkError.model }
            if httpsActive, let remote, let command = action.httpsCommand {
                try await sendHTTPS(action, command: command, remote: remote, ticket: ticket)
            } else if let client = link {
                _ = try await perform(action, client, ticket)
            } else {
                throw LinkError.connection
            }
            guard ticket == generation else { return }
            guard !directions.isEmpty else {
                message = "「\(action.label)」を送信しました"
                return
            }
            let next = directions.removeFirst()
            guard next.expires > .now else {
                directions.removeAll()
                message = "通信が遅いため、待機中の操作を取り消しました"
                return
            }
            action = next.action
        }
    }

    private func run(_ key: RemoteAction, test: Bool) async {
        failed = false
        if key == .app { message = "更新中…" }
        let ticket = generation
        defer {
            if ticket == generation {
                directionHold = nil
                heldDirection = nil
                busy = false
                sendingDirections = false
                deadline?.cancel()
            }
        }
        do {
            if key == .connect {
                let started = ContinuousClock.now
                guard privateIPv4(host) else { throw LinkError.address }
                let address = host
                let parallel = !test && quickConnect && address == history.first
                if parallel {
                    if try await verifiedRemote(address, ticket: ticket) {
                        if ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                            print("Tvia DIAL+HTTPS ready: \(started.duration(to: .now))")
                            fflush(nil)
                        }
                        return
                    }
                    guard ticket == generation, host == address else { return }
                    if ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                        print("Tvia ADB fallback: \(started.duration(to: .now))")
                        fflush(nil)
                    }
                    startHTTPSCheck()
                }
                let (client, identity) = try await makeLink(host, test)
                guard generation == ticket else { await client.close(); return }
                fingerprint = identity
                link = client
                watchdog(seconds: quickConnect ? 3 : 180)
                message = quickConnect ? "前回のテレビに接続中…" : "接続中です。テレビに確認が出たら指紋を照合してください"
                guard try await client.connect(timeout: quickConnect ? 2 : 160,
                                               throwOnUnauthorised: quickConnect, useTls: false),
                      ticket == generation else { throw LinkError.connection }
                let data = try await client.read("getprop ro.product.model")
                guard ticket == generation, address == host, Self.supported(data) else {throw LinkError.model}
                quickConnect = false
                verifiedHost = host
                adbReady = true
                fingerprint = ""
                if !test {
                    rememberHost()
                    message = identityConflict ? httpsNote : "接続しました"
                    if ProcessInfo.processInfo.environment["TVIA_TIMING"] == "1" {
                        print("Tvia ADB ready: \(started.duration(to: .now))")
                        fflush(nil)
                    }
                    busy = false
                    if !parallel { reconnectHTTPS() } else { learnDIALIfNeeded() }
                    return
                }
                report("機種を確認しました")
            }
            guard connected else { throw LinkError.connection }
            if key.httpsCommand != nil {
                if [.mute, .volumeUp, .volumeDown].contains(key) { volume = nil }
                try await sendKeys(key, ticket: ticket)
                return
            }
            if deferredADB && !adbReady {
                message = "ADBに接続中…"
                let readOnly = key == .app || key == .volume(nil)
                let expires = ContinuousClock.now + .milliseconds(800)
                let (ready, signal) = AsyncStream<Void>.makeStream()
                restoreADB(finished: { signal.finish() })
                // Only explicit state reads can wait out the whole connection.
                // Let a late connection finish for the next action, never replay this tap.
                let cutoff = Task {
                    let limit = readOnly ? ContinuousClock.now + .seconds(3) : expires
                    try? await Task.sleep(until: limit, clock: .continuous)
                    signal.finish()
                }
                if restoringADB {
                    var iterator = ready.makeAsyncIterator()
                    _ = await iterator.next()
                }
                cutoff.cancel()
                guard generation == ticket else { return }
                guard adbReady, foreground, verifiedHost == host, !identityConflict,
                      readOnly || ContinuousClock.now <= expires else {
                    message = restoringADB || adbReady
                        ? "ADBの準備が間に合わず操作を取り消しました。もう一度お試しください"
                        : "ADBに接続できません。HTTPSで操作できます"
                    return
                }
            }
            guard let client = link else { throw LinkError.connection }
            if case .tune(let show) = key {
                guard show.live(at: .now) else { throw LinkError.expired }
                message = "放送種別を確認中…"
                current = ""
                focus = ""
                watchdog(seconds: 8)
                let tuner = try await client.read(VIERATuner.query)
                guard generation == ticket else { return }
                guard show.live(at: .now) else { throw LinkError.expired }
                if !VIERATuner.isWatchingTerrestrial(tuner) {
                    message = "地デジに切り替え中…"
                    _ = try await perform(.terrestrial, client, ticket)
                    guard generation == ticket else { return }
                    try await Task.sleep(for: .milliseconds(700))
                    let result = try await perform(.app, client, ticket)
                    guard generation == ticket else { return }
                    guard result.steps?.first?.package == "com.panasonic.dtv.livetv" else {
                        message = "放送アプリを確認できず、チャンネル番号の送信を中止しました"
                        return
                    }
                    guard show.live(at: .now) else { throw LinkError.expired }
                }
            }
            if case .volume(let target) = key {
                if let target, !(0...Int(Int32.max)).contains(target) {
                    message = "音量の指定を確認してください"
                    return
                }
                watchdog(seconds: 8)
                volume = nil
                message = "音量を確認中…"
                _ = try await perform(.volume(nil), client, ticket)
                guard ticket == generation, let reading = volume else { return }
                if let target {
                    guard reading.range.contains(target) else {
                        message = "音量は \(reading.min)〜\(reading.max) の範囲で指定してください"
                        return
                    }
                    if reading.current != target {
                        message = "音量 \(target) を指定中…"
                        _ = try await perform(key, client, ticket)
                        guard ticket == generation else { return }
                    }
                }
                if let volume { message = "音量 \(volume.current) / \(volume.max)" }
                return
            }
            if key.requiresRecording {
                watchdog(seconds: 5)
                message = "録画の再生画面を確認中…"
                let step = try await perform(.app, client, ticket).steps?.first
                guard generation == ticket else { return }
                guard RemoteAction.isRecordingPlayer(package: step?.package, activity: step?.activity) else {
                    message = "録画を再生してから「\(key.label)」を押してください"
                    return
                }
            }
            if key.keyCommand != nil {
                if key == .sleep || key == .wake { cancelRecovery() }
                try await sendKeys(key, ticket: ticket)
                if ticket == generation, key == .wake, httpsSaved {
                    closeHTTPS()
                    scheduleRecovery(after: .seconds(2))
                }
                return
            }
            let keys: [RemoteAction] = test ? [.app, .home, .right, .left] : [.app]
            for step in keys {
                guard generation == ticket else {return}
                watchdog(seconds:22)
                let moved = step != .app
                let r = try await perform(step, client, ticket, observe: test)
                guard generation == ticket else { return }
                guard let pkg = r.steps?.compactMap({$0.package}).last else {
                    // A successful app observation can have no package in standby.
                    if !test, step == .app, r.steps?.count == 1 {
                        current = ""
                        focus = ""
                        message = "前面アプリがありません。スリープ中は電源ボタンから復帰できます"
                        return
                    }
                    throw moved ? LinkError.observation : LinkError.command
                }
                current = pkg
                let item = r.steps?.last?.focus
                focus = [item?["text"]?.value,item?["id"]?.value,item?["bounds"]?.value].compactMap{$0}.joined(separator:" ")
                if test { report("\(step.rawValue) · \(pkg)") }
                if moved && test {
                    print("focus \(item?["id"]?.value ?? "-") \(item?["bounds"]?.value ?? "-")")
                    fflush(nil)
                    if pkg != "com.amazon.tv.launcher" {throw LinkError.command}
                }
            }
            if test {
                report("実機テスト完了")
            } else {
                message = "前面アプリ：\(current)"
            }
        } catch {
            guard ticket == generation else {return}
            if let failure = error as? HTTPSDeliveryFailure {
                message = "「\(failure.action.label)」の送達不明。再送せず接続を確認します"
                if !adbReady {
                    let warning = "「\(failure.action.label)」の送達不明。再送せず切断しました"
                    disconnect(.connection)
                    message = warning
                } else if !identityConflict {
                    scheduleRecovery(after: .milliseconds(300), preserveWarning: true)
                }
                return
            }
            if error is CancellationError, directionHold != nil, pendingKey == nil {
                message = "長押しを送信前に取り消しました"
                return
            }
            if case LinkError.expired = error {
                message = LinkError.expired.localizedDescription
                return
            }
            if case LinkError.volume = error, pendingKey == nil {
                message = LinkError.volume.localizedDescription
                return
            }
            if case ADBError.authenticationFailed = error {
                disconnect(.connection)
                message = "再認証が必要です。接続設定から接続し、テレビと指紋を照合してください"
                return
            }
            fail(error as? LinkError ?? .connection)
        }
    }
}

struct Control: View {
    @StateObject private var tv = Television(dial: .live)
    @Environment(\.scenePhase) private var phase

    var body: some View {
        RemotePanel(tv: tv) { action in
            tv.submit(action)
        }
        .onChange(of: phase, initial: true) { _, state in tv.sceneChanged(state) }
    }
}

private struct RemotePanel: View {
    @ObservedObject var tv: Television
    let send: (RemoteAction) -> Void
    @State private var panel = Panel.numbers
    @State private var showConnection = false
    @State private var showTools = false
    @AppStorage("remoteFavoriteApp") private var favoriteApp = ""
    @StateObject private var guide = GuideStore()
    @State private var showGuide = false
    @State private var showVolume = false
    @State private var showPower = false
    @State private var showLimitations = false
    @Environment(\.scenePhase) private var phase
    @State private var pin = ""
    @State private var confirmForget = false
    @AppStorage("volumeShortcut") private var shortcut = -1
    @FocusState private var editing: Bool

    private var state: String {
        if tv.searching { return tv.history.isEmpty ? "検索中" : "テレビを再検索中" }
        if tv.identityConflict { return "証明書を確認してください" }
        if tv.deferredADB { return "接続済み · HTTPS" }
        if tv.connected && !tv.adbReady { return "接続済み · HTTPSのみ" }
        if tv.failed { return "エラー・未接続" }
        if tv.connected { return tv.httpsActive ? "接続済み · HTTPS" : "接続済み · ADB" }
        return tv.busy ? "接続中" : "未接続"
    }

    // Keep the control pad in its own region, even when the fold is off-center
    // in local coordinates because of safe areas or window chrome.
    private func division(in geometry: GeometryProxy) -> CGRect? {
        #if compiler(>=6.4)
        if #available(iOS 27.1, macOS 27.1, *) {
            for region in geometry.reservedRegions(kind: .division, options: .includeInactive) {
                let rect = region.frame
                let margin = region.margins
                if rect.height > rect.width, rect.midX > 0, rect.midX < geometry.size.width {
                    return CGRect(x: rect.minX - margin.leading, y: 0,
                                  width: rect.width + margin.leading + margin.trailing, height: geometry.size.height)
                }
                if rect.width > rect.height, rect.midY > 0, rect.midY < geometry.size.height {
                    return CGRect(x: 0, y: rect.minY - margin.top, width: geometry.size.width,
                                  height: rect.height + margin.top + margin.bottom)
                }
            }
        }
        #endif
        return nil
    }

    // GeometryReader is already inside the safe area. Only reserve the part
    // of a top cutout that still intersects the leading pane in local space.
    private func topClearance(in geometry: GeometryProxy, width: CGFloat) -> CGFloat {
        #if compiler(>=6.4)
        if #available(iOS 27.1, macOS 27.1, *) {
            let top = CGRect(x: 0, y: 0, width: width, height: 64)
            return geometry.reservedRegions(kind: .occlusion)
                .filter { $0.frame.intersects(top) && $0.frame.height < geometry.size.height / 2 }
                .map { max(0, $0.frame.maxY + $0.margins.bottom) }.max() ?? 0
        }
        #endif
        return 0
    }

    private var connectionSettings: some View {
        VStack {
            HStack {
                Text("接続設定").font(.title2.bold())
                Spacer()
                Button("閉じる") { showConnection = false }.frame(minHeight: 44)
            }
            ScrollView {
                Text(tv.message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom)
                if tv.busy {
                    Button("中止") { tv.stopManually() }.frame(minHeight: 44)
                }
                connection
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding()
        .frame(maxWidth: 460)
        #if os(macOS)
        .frame(width: 380, height: 500)
        #endif
        .tint(.mint)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let fold = division(in: geometry)
            let across = fold.map { $0.height > $0.width } ?? (size.width >= 680 && size.width > size.height)
            let split = across ? (fold?.minX ?? size.width / 2) : (fold?.minY ?? max(0, size.height - 354))
            let end = across ? (fold?.maxX ?? split) : (fold?.maxY ?? split)
            let compact = !across && fold == nil && size.height < 665
            let layout = across ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            let clearance = topClearance(in: geometry, width: across ? split : size.width)
            Group {
                let shortGuide = compact && showGuide
                let first = max(0, shortGuide ? size.height - 234 : compact ? 112 + clearance : split)
                let gap = compact ? 0 : max(0, end - split)
                layout {
                    let inset = max(across ? 18 : 6, clearance + 6)
                    let available = max(0, (across ? size.height : first) - inset - 6)
                    Group {
                        if showGuide {
                            VStack(spacing: 6) {
                                header
                                GuidePanel(guide: guide, tv: tv, send: send) { showGuide = false }
                            }
                        } else {
                            ScrollView {
                                VStack(spacing: 6) {
                                    header
                                    if compact { toolButtons } else { tools }
                                }
                                .frame(minHeight: available)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    .padding(.horizontal, across ? 18 : 12)
                    .padding(.top, inset)
                    .padding(.bottom, 6)
                    .frame(maxWidth: 460)
                    .frame(width: across ? first : size.width, height: across ? size.height : first)
                    Color.clear.frame(width: across ? gap : 0, height: across ? 0 : gap)
                    let width = across ? max(0, size.width - end) : size.width
                    let height = across ? size.height : max(0, size.height - first - gap)
                    ScrollView {
                        fixedKeys(padWidth: min(208, width * 0.55), reduced: shortGuide)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(maxWidth: 440, minHeight: height, alignment: across || fold != nil ? .center : .bottom)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: width, height: height)
                }
            }
        }
        .background(Color(red: 0.045, green: 0.08, blue: 0.13).ignoresSafeArea())
        .tint(.white)
        .sheet(isPresented: $showConnection) { connectionSettings }
        .onChange(of: tv.searching) { wasSearching, searching in
            if wasSearching && !searching && phase == .active && !tv.busy && !tv.connected &&
                (tv.history.isEmpty || !tv.candidates.isEmpty) {
                showConnection = true
            }
        }
        .sheet(isPresented: $showTools) {
            VStack {
                HStack {
                    Text(tv.message).font(.caption).lineLimit(2)
                    Spacer()
                    Button("閉じる") { showTools = false }.frame(minHeight: 44)
                }
                tools
            }
            .padding()
            .presentationDetents([.height(390), .large])
        }
        .alert("テレビの4桁のPIN", isPresented: $tv.waitingForPIN) {
            TextField("PIN", text: $pin)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("登録") {
                tv.registerHTTPS(pin: pin)
                pin = ""
            }
            .disabled(!HTTPSRemote.validPIN(pin))
            Button("キャンセル", role: .cancel) { pin = ""; tv.cancelPIN() }
        } message: {
            Text("Tviaの登録番号を確認してください。次回からこの端末のキーチェーンを使います。")
        }
        .alert("付属リモコンで使う機能", isPresented: $showLimitations) {
            Button("閉じる") {}
        } message: {
            Text("Alexaへの音声送信には対応していません。チャプター移動、1.3倍再生、30秒送りはVIERAの録画再生画面で使えます。10/0は0キーを送信します。")
        }
        .sheet(isPresented: $showVolume) {
            VolumePanel(tv: tv, shortcut: $shortcut, send: send)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: phase) { _, state in
            if state == .background {
                pin = ""
                showPower = false
            }
        }
        .onChange(of: tv.connected) { _, _ in
            pin = ""
            showPower = false
            showTools = false
            showVolume = false
            if tv.connected { showConnection = false }
        }
        .onChange(of: tv.needsApproval) { _, needsApproval in
            if needsApproval { showConnection = true }
        }
        .onChange(of: tv.message) { _, message in
            if !tv.busy || !tv.fingerprint.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var guideButton: some View {
        Button {
            if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
                guide.isPreview = true
            }
            showGuide.toggle()
        } label: {
            Label(showGuide ? "一覧を閉じる" : tv.connected ? "放送中の番組" : "放送中", systemImage: "list.bullet.rectangle")
                .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: tv.connected ? .infinity : nil, minHeight: 44)
                .background(.white.opacity(tv.connected ? 0.095 : 0), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint("EPG.pwから東京の番組表を取得します")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text((tv.connected && tv.message != "接続しました") || tv.failed || tv.searching ? tv.message : "Tvia")
                    .font(.caption).lineLimit(2).minimumScaleFactor(0.8)
                    .foregroundStyle(tv.failed ? Color.orange : .secondary)
                    .accessibilityIdentifier("remote.status")
                HStack {
                    if (tv.busy || tv.searching) && !tv.connected {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    }
                    Text(state).font(.subheadline.bold())
                }
                .foregroundStyle(tv.connected ? Color.white : .secondary)
            }
            Spacer()
            if tv.connected {
                key(.input, "rectangle.on.rectangle").frame(width: 44)
                key(.quickSettings, "gearshape").frame(width: 44)
            } else {
                if tv.busy || tv.searching {
                    Button("中止") { tv.stopManually() }.frame(minHeight: 44)
                } else if !tv.history.isEmpty {
                    Button("再接続") {
                        if let last = tv.history.first {
                            tv.host = last
                            tv.submit(.connect, quick: true)
                        }
                    }.frame(minHeight: 44)
                }
                Button("接続設定") { showConnection = true }
                    .frame(minHeight: 44)
                    .tint(.mint)
            }
            if tv.connected {
                Menu {
                    Text(tv.message)
                    if !tv.dialNote.isEmpty { Text(tv.dialNote) }
                    if !tv.adbReady {
                        Button(tv.restoringADB ? "ADBに接続中…" : tv.deferredADB ? "ADBに接続" : "ADBに再接続") { tv.restoreADB() }
                            .disabled(tv.restoringADB || tv.busy)
                    }
                    if !tv.current.isEmpty { Text(tv.current) }
                    if !tv.focus.isEmpty { Text(tv.focus) }
                    Button { send(.app) } label: {
                        Label(RemoteAction.app.label, systemImage: "arrow.clockwise")
                    }
                    .disabled(!tv.canSend(.app))
                    if !tv.httpsNote.isEmpty { Text(tv.httpsNote) }
                    if tv.restoringHTTPS {
                        Text("HTTPSを確認中…")
                    } else if !tv.httpsActive {
                        if tv.httpsSaved {
                            Button("HTTPSに再接続（PIN不要）") { tv.reconnectHTTPS() }
                                .disabled(tv.busy)
                        }
                        Button(tv.httpsSaved ? "HTTPSを再登録" : "HTTPSを登録") {
                            pin = ""
                            tv.registerHTTPS()
                        }.disabled(tv.busy)
                    }
                    if !tv.identityConflict && !tv.restoringHTTPS && !tv.httpsActive && !tv.httpsNote.isEmpty {
                        Button("リモコンサービスを起動（テレビ復帰あり）") {
                            tv.startHTTPSService()
                        }.disabled(tv.busy)
                    }
                    if tv.httpsSaved && !tv.restoringHTTPS {
                        Button("HTTPS登録を解除", role: .destructive) { tv.forgetHTTPS() }
                            .disabled(tv.busy)
                    }
                    Button { showLimitations = true } label: {
                        Label("付属リモコンとの違い", systemImage: "info.circle")
                    }
                    Button(role: .destructive) { tv.stopManually() } label: {
                        Label("切断", systemImage: "wifi.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("接続メニュー")
                .accessibilityHint("前面アプリの更新とテレビからの切断")
                Button { showPower = true } label: {
                    Image(systemName: "power")
                        .font(.title3.bold())
                        .foregroundStyle(.red)
                        .frame(width: 48, height: 48)
                        .background(.red.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("テレビの電源")
                .accessibilityHint("復帰またはスリープを選択します")
                .accessibilityIdentifier("remote.power")
                .disabled(!tv.canSend(.wake))
                .confirmationDialog("テレビの電源", isPresented: $showPower, titleVisibility: .visible) {
                    Button(RemoteAction.wake.label) { send(.wake) }
                    Button(RemoteAction.sleep.label, role: .destructive) { send(.sleep) }
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    Text("スリープにするとテレビとの接続が切れる場合があります。")
                }
            }
        }
    }

    private var fingerprintDetails: some View {
        VStack(spacing: 8) {
            Text("接続鍵の指紋").font(.headline)
            Text(tv.fingerprint).font(.body.monospaced()).textSelection(.enabled)
            if ProcessInfo.processInfo.environment["FIRETV_TEST"] == "navigation" {
                Text("テスト用の一時鍵です。指紋を照合し、今回だけ許可してください。").font(.footnote)
            } else {
                Text("自分のテレビで指紋が一致した場合のみ許可してください。「常に許可」を選ぶと、この端末の鍵で次回からもADB接続できます。")
                    .font(.footnote)
            }
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !tv.busy {
                Toggle("自動接続", isOn: $tv.automatic)
                Text("起動・復帰時は前回のテレビに直接接続します。初回や接続できないときに検索します。信頼できるネットワークでのみ有効にしてください。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    if tv.searching { tv.stopSearch() } else { tv.discover(auto: false) }
                } label: {
                    HStack {
                        if tv.searching { ProgressView().controlSize(.small) }
                        Label(tv.searching ? "検索を中止" : "Fire TVを探す", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                ForEach(tv.candidates, id: \.self) { candidate in
                    Button { tv.choose(candidate) } label: {
                        HStack {
                            Image(systemName: "tv")
                            Text(candidate.name).lineLimit(1)
                            Spacer()
                            Text(candidate.host).font(.footnote.monospacedDigit())
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            TextField("テレビのIPv4アドレス", text: $tv.host)
                .focused($editing)
                #if os(macOS)
                .onChange(of: tv.host) { _, _ in if editing { tv.stopSearch() } }
                #else
                .onChange(of: editing) { _, focused in if focused { tv.stopSearch() } }
                #endif
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospacedDigit())
                .disabled(tv.busy)
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
            if !tv.busy && !tv.history.isEmpty {
                Menu {
                    ForEach(tv.history, id: \.self) { address in
                        Button(address) { tv.stopSearch(); tv.host = address }
                    }
                    Divider()
                    Button("履歴をすべて削除", role: .destructive) { tv.clearHistory() }
                } label: {
                    Label("接続履歴", systemImage: "clock.arrow.circlepath")
                        .frame(minHeight: 44)
                }
            }
            if !tv.fingerprint.isEmpty {
                fingerprintDetails
            } else if !tv.busy {
                Button {
                    editing = false
                    send(.connect)
                } label: {
                    Text(RemoteAction.connect.label).font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                .disabled(tv.host.isEmpty)
                Button("接続鍵と履歴を削除", role: .destructive) { confirmForget = true }
                    .font(.footnote)
                    .frame(minHeight: 44)
                    .confirmationDialog("この端末のADB接続鍵、HTTPS登録、履歴を削除しますか？", isPresented: $confirmForget,
                                        titleVisibility: .visible) {
                        Button("削除する", role: .destructive) { tv.forgetIdentity() }
                    } message: {
                        Text("テレビ側の許可リストは変わりません。次の接続には新しい鍵の承認が必要です。")
                    }
            }
        }
    }

    private enum Panel: String, CaseIterable {
        case numbers = "選局", controls = "操作", apps = "アプリ", more = "その他"
    }

    private var toolButtons: some View {
        HStack(spacing: 5) {
            ForEach(Panel.allCases, id: \.self) { item in
                Button {
                    panel = item
                    showTools = true
                } label: {
                    Text(item.rawValue).font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var tools: some View {
        VStack(spacing: 6) {
            Picker("操作パネル", selection: $panel) {
                ForEach(Panel.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minHeight: 36)
            Group {
                switch panel {
                case .numbers: numberKeys
                case .controls: controlKeys
                case .apps: appKeys
                case .more: moreKeys
                }
            }
            .frame(minHeight: 191, alignment: .top)
        }
        .padding(6)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
    }

    private var colorKeys: some View {
        HStack(spacing: 8) {
            colorKey(.blue, .blue)
            colorKey(.red, .red)
            colorKey(.green, .green)
            colorKey(.yellow, .yellow)
        }
    }

    private func colorKey(_ action: RemoteAction, _ color: Color) -> some View {
        Button {
            send(action)
        } label: {
            VStack(spacing: 5) {
                Text(action.label).font(.subheadline.bold()).foregroundStyle(.white)
                Capsule().fill(color).frame(width: 32, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tv.canSend(action))
        .accessibilityLabel("\(action.label)ボタン")
        .accessibilityIdentifier("remote.\(action.rawValue)")
    }

    private var numberKeys: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                key(.terrestrial)
                key(.bs)
                key(.cs)
                key(.satellite4K)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(RemoteNumber.allCases, id: \.self) { key(.number($0)) }
            }
        }
    }

    private var controlKeys: some View {
        VStack(spacing: 5) {
            colorKeys
            directionPad
        }
    }

    private var directionPad: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                padKey(.chapterPrev, "backward.end.fill")
                padKey(.up, "chevron.up")
                padKey(.chapterNext, "forward.end.fill")
            }
            HStack(spacing: 5) {
                padKey(.left, "chevron.left")
                padKey(.select)
                padKey(.right, "chevron.right")
            }
            HStack(spacing: 5) {
                padKey(.speed13, title: "1.3倍")
                padKey(.down, "chevron.down")
                padKey(.skip30, title: "+30秒")
            }
        }
    }

    private var appKeys: some View {
        VStack(spacing: 5) {
            HStack {
                if let favorite = TVApp(rawValue: favoriteApp) {
                    key(.launch(favorite), "star.fill", title: favorite.target.name)
                }
                Menu {
                    Picker("マイアプリ", selection: $favoriteApp) {
                        Text("未登録").tag("")
                        ForEach(TVApp.allCases, id: \.self) { app in
                            Text(app.target.name).tag(app.rawValue)
                        }
                    }
                } label: {
                    Label(favoriteApp.isEmpty ? "マイアプリを登録" : "変更", systemImage: "star")
                        .frame(minHeight: 44)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(TVApp.allCases.filter { $0 != .recordings }, id: \.self) { key(.launch($0)) }
            }
        }
    }

    private var moreKeys: some View {
        VStack(spacing: 5) {
            HStack { key(.input); key(.quickSettings) }
            HStack { key(.tv); key(.data) }
            HStack { key(.info); key(.audio); key(.captions) }
            HStack {
                key(.rewind, "backward.fill")
                key(.playPause, "playpause.fill")
                key(.stop, "stop.fill")
                key(.fastForward, "forward.fill")
            }
        }
    }

    private var volumeKey: some View {
        Button {
            showVolume = true
            send(.volume(nil))
        } label: {
            Text("音量指定").font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!tv.canSend(.volume(nil)))
    }

    private func fixedKeys(padWidth: CGFloat, reduced: Bool) -> some View {
        VStack(spacing: 6) {
            if !reduced {
                HStack(spacing: 6) {
                    key(.guide, "calendar", title: "番組表")
                    guideButton
                    if shortcut >= 0 {
                        Button { send(.volume(shortcut)) } label: {
                            Text("★ \(shortcut)").bold().frame(width: 56, height: 44)
                                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .disabled(!tv.canSend(.volume(nil)))
                        .accessibilityLabel("音量を\(shortcut)に設定")
                    }
                }
                HStack(spacing: 6) {
                    key(.terrestrial, "tv", title: "テレビ", stacked: true)
                    key(.launch(.recordings), "list.bullet.rectangle", title: "録画一覧", stacked: true)
                    key(.launch(.youtube), "play.rectangle.fill", title: "YouTube", stacked: true)
                    key(.launch(.netflix), "film", title: "Netflix", stacked: true)
                }
            }
            HStack(spacing: 6) {
                VStack(spacing: 5) {
                    padKey(.volumeUp, "speaker.plus.fill")
                    padKey(.volumeDown, "speaker.minus.fill")
                    volumeKey
                }
                directionPad
                    .frame(width: padWidth)
                VStack(spacing: 5) {
                    padKey(.channelUp, title: "CH＋")
                    padKey(.channelDown, title: "CH−")
                    padKey(.mute, "speaker.slash.fill")
                }
            }
            HStack(spacing: 6) {
                key(.back, "arrow.uturn.backward", title: "戻る")
                key(.home, "house.fill", title: "ホーム")
                key(.menu, "line.3.horizontal", title: "メニュー")
            }
        }
    }

    @ViewBuilder private func padKey(_ action: RemoteAction, _ icon: String? = nil, title: String? = nil) -> some View {
        if action.isDirection, tv.httpsActive, let icon {
            DirectionButton(tv: tv, action: action, icon: icon) { send(action) }
        } else {
            key(action, icon, title: title, height: 52)
        }
    }

    private func key(_ action: RemoteAction, _ icon: String? = nil, title: String? = nil,
                     stacked: Bool = false, height: CGFloat = 44) -> some View {
        let primary = action.isDirection || action == .select
        let label = title ?? action.label
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 4))
        return Button { send(action) } label: {
            layout {
                if let icon {
                    Image(systemName: icon).font(title == nil ? .title3.bold() : .body)
                }
                if icon == nil || title != nil {
                    if case .number = action {
                        Text(label).font(.title3.bold().monospacedDigit())
                    } else {
                        Text(label).font(action == .select ? .headline : .subheadline.bold())
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, minHeight: stacked ? 54 : height)
            .foregroundStyle(action == .select ? Color.black : .white)
            .background(.white.opacity(action == .select ? 1 : (primary ? 0.19 : 0.095)),
                        in: RoundedRectangle(cornerRadius: action == .select ? 26 : 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tv.canSend(action))
        .accessibilityLabel(action == .terrestrial && stacked ? "テレビ、地デジ" : action.label)
        .accessibilityIdentifier("remote.\(action.rawValue)")
        .accessibilityHint(action == .select ? "テレビで選択先を確認してから実行してください" : "")
    }
}

// Observe the native button press so taps, keyboard activation and VoiceOver
// retain the same action. A recognized hold consumes the release-time tap.
private struct DirectionButton: View {
    @ObservedObject var tv: Television
    let action: RemoteAction
    let icon: String
    let tap: () -> Void
    @State private var timer: Task<Void, Never>?
    @State private var hold: DirectionHold?
    @Environment(\.scenePhase) private var phase

    private struct PressStyle: ButtonStyle {
        let changed: (Bool) -> Void
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.55 : 1)
                .onChange(of: configuration.isPressed) { _, pressed in changed(pressed) }
        }
    }

    private func finish() {
        timer?.cancel()
        timer = nil
        hold?.end()
    }

    var body: some View {
        Button {
            timer?.cancel()
            if hold == nil { tap() } else { hold?.end() }
        } label: {
            Image(systemName: icon)
                .font(.title3.bold())
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(.white)
                .background(.white.opacity(0.19), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle { pressed in
            finish()
            guard pressed else { return }
            hold = nil
            timer = Task {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                hold = tv.beginHold(action)
            }
        })
        .disabled(tv.heldDirection != action && !tv.canSend(action))
        .onChange(of: phase) { _, phase in
            if phase != .active { finish() }
        }
        .onDisappear { finish() }
        .accessibilityLabel(action.label)
        .accessibilityIdentifier("remote.\(action.rawValue)")
        .accessibilityHint("長押しすると最大2秒間、連続で移動します")
    }
}

@MainActor private func remotePreview(connected: Bool = false, busy: Bool = false, failed: Bool = false) -> some View {
    let tv = Television(host: "")
    tv.adbReady = connected
    tv.busy = busy
    if failed {
        tv.failed = true
        tv.message = Television.unknownDelivery(.right)
    } else if connected {
        tv.current = "example.launcher"
        tv.focus = "ホーム（モック）"
        tv.message = "接続しました"
    } else if busy {
        tv.fingerprint = Array(repeating: "AB", count: 16).joined(separator: ":")
        tv.message = "テレビに確認が出たら指紋を照合してください"
    }
    return RemotePanel(tv: tv, send: { _ in }).preferredColorScheme(.dark)
}

#Preview("接続前") { remotePreview() }
#Preview("接続中") { remotePreview(busy: true) }
#Preview("操作可能") { remotePreview(connected: true) }
#Preview("エラー") { remotePreview(failed: true) }

private struct VolumePanel: View {
    @ObservedObject var tv: Television
    @Binding var shortcut: Int
    let send: (RemoteAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("音量を指定").font(.title2.bold())
                    Spacer()
                    Button("閉じる") { dismiss() }.frame(minHeight: 44)
                }
                if let volume = tv.volume {
                    let value = min(volume.max, max(volume.min, chosen ?? volume.current))
                    Text("現在 \(volume.current) / \(volume.max)" + (volume.muted == true ? " ・ 消音中" : ""))
                        .foregroundStyle(.secondary)
                    Stepper(value: Binding(get: { value }, set: { chosen = $0 }), in: volume.range) {
                        Text("\(value)").font(.largeTitle.bold()).monospacedDigit()
                    }
                    if volume.min < volume.max {
                        Slider(value: Binding(get: { Double(value) }, set: { chosen = Int($0.rounded()) }),
                               in: Double(volume.min)...Double(volume.max), step: 1)
                            .accessibilityLabel("指定する音量")
                    }
                    Button {
                        send(.volume(value))
                        dismiss()
                    } label: {
                        Text("音量を \(value) にする").bold().frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
                    Button(shortcut == value ? "ショートカットを削除" : "★ \(value) をリモコンに保存") {
                        shortcut = shortcut == value ? -1 : value
                        dismiss()
                    }
                    .frame(minHeight: 44)
                } else if tv.busy {
                    ProgressView("音量を確認中…")
                } else {
                    Text(tv.message)
                    Button("再取得") { send(.volume(nil)) }
                }
                Text("メディア音量の値です。テレビや外部スピーカーの表示と異なる場合があります。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(22)
        }
        .tint(.mint)
        .background(Color(red: 0.045, green: 0.08, blue: 0.13))
        #if os(macOS)
        .frame(width: 400, height: 440)
        #endif
    }
}

private final class GuideSource: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func fetch() async throws -> [Listing] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: GuideSource(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://epg.pw/xmltv/epg_JP.xml")!
        let (file, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 32_000_000 else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        return try GuideXML.parseEPGPW(Data(contentsOf: file, options: .mappedIfSafe))
    }
}

@MainActor private final class GuideStore: ObservableObject {
    var isPreview = false
    @Published var listings = [Listing]()
    @Published var updated: Date?
    @Published var loading = false
    @Published var error: String?

    func refresh(force: Bool = false) async {
        guard !loading, !isPreview else { return }
        if !force, let updated, Date.now.timeIntervalSince(updated) < 3 * 3600,
           listings.contains(where: { $0.live(at: .now) }) { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await GuideSource.fetch()
            try Task.checkCancellation()
            guard result.contains(where: { $0.live(at: .now) }) else {
                listings = []
                updated = nil
                error = "現在の番組情報がありません。時間をおいて更新してください。"
                return
            }
            listings = result
            updated = .now
        } catch GuideError.inconsistentClock {
            listings = []
            updated = nil
            error = "配信元の放送時刻を確認できないため、番組表を表示できません。"
        } catch {
            if !Task.isCancelled { self.error = "番組表を取得できません。通信状況を確認してください。" }
        }
    }
}

private struct GuidePanel: View {
    @ObservedObject var guide: GuideStore
    @ObservedObject var tv: Television
    let send: (RemoteAction) -> Void
    var close: (() -> Void)?

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("放送中").font(.headline)
                Text("東京・地デジ").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { Task { await guide.refresh(force: true) } } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }
                .disabled(guide.loading)
                .accessibilityLabel("番組表を更新")
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("番組一覧を閉じる")
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if guide.loading { ProgressView("番組表を取得中…") }
                    if let error = guide.error { Text(error).foregroundStyle(.orange) }
                    if !tv.adbReady && !tv.deferredADB { Text("ADB接続後に選局できます") }
                    if !guide.listings.isEmpty {
                        TimelineView(.everyMinute) { context in
                            VStack(spacing: 5) {
                                ForEach(TokyoStation.allCases, id: \.self) { station in
                                    row(station, at: context.date)
                                }
                            }
                        }
                    }
                    if let updated = guide.updated { Text("更新 \(GuideTime.display(updated))（日本時間）") }
                    Text("番組は変更になる場合があります。東京の標準リモコン番号で選局します。")
                    Link("番組情報の提供元  EPG.pw", destination: URL(string: "https://www.epg.pw/xmltv.html")!)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
        .tint(.white)
        .buttonStyle(.plain)
        .task { await guide.refresh() }
    }

    private func row(_ station: TokyoStation, at now: Date) -> some View {
        let shows = guide.listings.filter { $0.station == station }
        let live = shows.first { $0.live(at: now) }
        let next = shows.first { $0.start >= (live?.end ?? now) }
        return Button {
            guard let live, live.live(at: .now), tv.canSend(.tune(live)) else { return }
            send(.tune(live))
        } label: {
            HStack(spacing: 10) {
                Text("\(station.rawValue)").font(.headline.monospacedDigit())
                    .frame(width: 32, height: 32).background(.white.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(station.source.name).bold()
                        Spacer()
                        if let live {
                            Text("残り \(Int(ceil(live.end.timeIntervalSince(now) / 60)))分")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    Text(live?.title ?? "現在の番組情報なし").font(.subheadline.bold())
                        .lineLimit(2).multilineTextAlignment(.leading)
                    if let next {
                        Text("次  \(GuideTime.display(next.start))  \(next.title)")
                            .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
            .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(live == nil || !tv.canSend(.terrestrial))
        .accessibilityHint("現在放送中のチャンネルに切り替えます")
    }
}

@MainActor private func guidePreview() -> some View {
    let tv = Television(host: "")
    tv.adbReady = true
    tv.message = "接続しました"
    let guide = GuideStore()
    guide.isPreview = true
    let now = Date.now
    let titles = ["世界の街を歩く", "きょうのキッチン", "街角ニュース", "夜の音楽室",
                  "ぶらり鉄道旅", "水辺の生きもの", "週末スポーツ", "星空散歩"]
    for (index, station) in TokyoStation.allCases.enumerated() {
        let end = now.addingTimeInterval(Double(8 + index * 5) * 60)
        guide.listings.append(Listing(station: station, title: titles[index], start: end - 3600, end: end))
        guide.listings.append(Listing(station: station, title: titles[(index + 3) % titles.count],
                                      start: end, end: end + 1800))
    }
    guide.updated = now
    return GuidePanel(guide: guide, tv: tv, send: { _ in }).preferredColorScheme(.dark)
}

@MainActor private func volumePreview() -> some View {
    let tv = Television(host: "")
    tv.adbReady = true
    tv.volume = StreamVolume(current: 4, min: 0, max: 15, muted: false)
    return VolumePanel(tv: tv, shortcut: .constant(-1), send: { _ in }).preferredColorScheme(.dark)
}

#Preview("番組から選局") { guidePreview() }
#Preview("音量指定") { volumePreview() }
