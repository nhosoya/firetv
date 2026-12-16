import SwiftUI
import FireTVCore
import SwiftADB
import Network
import CryptoKit

@main struct FireTV: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                Control().tabItem { Label("テレビ",systemImage:"tv") }
                Dashboard().tabItem { Label("自己診断",systemImage:"checkmark.seal") }
            }
            .preferredColorScheme(.dark)
            #if os(macOS)
            .frame(width:480,height:790)
            #endif
        }
        #if os(macOS)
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
    case address, model, command, timeout, connection, observation, rejected, volume
    var errorDescription: String? {
        switch self {
        case .volume: "音量を取得できません。テレビの音量表示を確認してください"
        case .rejected: "テレビがキー操作を拒否しました。再送せず切断しました"
        case .observation: "キーは送信済みです。画面の変化を確認できず切断しました"
        case .address: "テレビのプライベートIPv4アドレスを確認してください"
        case .model: "対象のテレビと機種が一致しません"
        case .command: "操作結果を確認できませんでした。自動再送はしません"
        case .timeout: "接続または応答がタイムアウトしました"
        case .connection: "テレビと接続できません。Wi-Fiと接続許可を確認してください"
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

enum RemoteAction: Equatable {
    case connect, app, up, down, left, right, select, back, home

    case volumeUp, volumeDown, mute
    case playPause, stop, rewind, fastForward
    case menu, guide, tv, channelUp, channelDown
    case terrestrial, bs, cs, info, captions, audio

    case volume(Int?)

    var isDirection: Bool {
        switch self {
        case .up, .down, .left, .right: true
        default: false
        }
    }

    // Keep this allowlist in sync with internal/firetv/client.go.
    private var definition: (label: String, code: Int?, token: String) {
        switch self {
        case .connect: ("接続する", nil, "connect")
        case .app: ("前面アプリを更新", nil, "app")
        case .home: ("ホーム", 3, "home")
        case .back: ("戻る", 4, "back")
        case .up: ("上", 19, "up")
        case .down: ("下", 20, "down")
        case .left: ("左", 21, "left")
        case .right: ("右", 22, "right")
        case .select: ("決定", 23, "select")
        case .volumeUp: ("音量を上げる", 24, "volume_up")
        case .volumeDown: ("音量を下げる", 25, "volume_down")
        case .mute: ("消音・解除", 164, "mute")
        case .playPause: ("再生・一時停止", 85, "play_pause")
        case .stop: ("停止", 86, "stop")
        case .rewind: ("早戻し", 89, "rewind")
        case .fastForward: ("早送り", 90, "fast_forward")
        case .menu: ("メニュー", 82, "menu")
        case .guide: ("番組表", 172, "guide")
        case .tv: ("テレビ放送", 170, "tv")
        case .channelUp: ("チャンネル＋", 166, "channel_up")
        case .channelDown: ("チャンネル−", 167, "channel_down")
        case .terrestrial: ("地デジ", 236, "terrestrial")
        case .bs: ("BS", 238, "bs")
        case .cs: ("CS", 239, "cs")
        case .info: ("番組情報", 165, "info")
        case .captions: ("字幕", 175, "captions")
        case .audio: ("音声切替", 222, "audio_track")
        case .volume(let value):
            if let value { ("音量 \(value)", nil, "volume:\(value)") }
            else { ("音量を確認", nil, "volume") }
        }
    }

    var rawValue: String { definition.token }
    var label: String { definition.label }
    static let volumeCommand = "cmd media_session volume --stream 3"
    var keyCommand: String? {
        if case .volume(let value?) = self {
            return "\(Self.volumeCommand) --set \(value) --get"
        }
        return definition.code.map { "input keyevent \($0)" }
    }

}

@MainActor final class Television: ObservableObject {
    @Published var host: String

    @Published private(set) var history: [String]
    private let defaults: UserDefaults?
    private static let historyKey = "verifiedTVAddresses"

    init(host: String? = nil, defaults: UserDefaults? = nil) {
        // Explicit hosts (including previews and tests) never touch real preferences.
        let store = defaults ?? (host == nil ? UserDefaults.standard : nil)
        let saved = store?.stringArray(forKey: Self.historyKey) ?? []
        self.defaults = store
        self.history = saved
        self.host = host ?? ProcessInfo.processInfo.environment["FIRETV_HOST"] ?? saved.first ?? ""
    }

    func clearHistory() {
        guard !busy, !connected else { return }
        history = []
        host = ""
        defaults?.removeObject(forKey: Self.historyKey)
    }

    private func rememberHost() {
        guard let defaults else { return }
        history = [host] + history.filter { $0 != host }.prefix(4)
        defaults.set(history, forKey: Self.historyKey)
    }

    @Published var message = "同じWi-Fiのテレビに接続してください"
    @Published var fingerprint = ""
    @Published var current = ""
    @Published var focus = ""
    @Published var connected = false
    @Published var busy = false
    @Published var failed = false
    @Published var volume: StreamVolume?
    @Published private(set) var sendingDirections = false
    @Published private var directions: [(action: RemoteAction, expires: ContinuousClock.Instant)] = []
    private var pendingKey: RemoteAction?
    private var link: AdbConnection?
    private var generation = 0
    private var deadline: Task<Void,Never>?
    private var tapped = false

    func report(_ message: String) {
        self.message = message
        print("FireTV: \(message)")
        fflush(nil)
    }

    fileprivate static func unknownDelivery(_ key: RemoteAction) -> String {
        "「\(key.label)」の送達は不明です。再送せず切断しました。テレビ画面を確認してください。"
    }

    func disconnect(_ error: LinkError? = nil) {
        guard connected || busy else { return }
        generation += 1
        volume = nil
        sendingDirections = false
        directions.removeAll()
        deadline?.cancel()
        if let old = link {Task {await old.close()}}
        link = nil
        connected = false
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

    func watchdog(seconds: Int) {
        deadline?.cancel()
        deadline = Task {
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            disconnect(.timeout)
        }
    }

    private func read(_ client: AdbConnection, _ command: String) async throws -> Data {
        let stream = try await client.open(destination:"exec:"+command)
        var data = Data()
        do {
            while true {
                let chunk = try await stream.read()
                if chunk.isEmpty {break}
                guard data.count + chunk.count <= 4*1024*1024 else {throw LinkError.command}
                data.append(chunk)
            }
        } catch ADBError.streamClosed {}
        guard await client.isConnectionEstablished() else {throw LinkError.connection}
        return data
    }

    private func perform(_ step: RemoteAction, _ client: AdbConnection, _ ticket: Int, observe: Bool = false) async throws -> Event.Result {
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
            case ["shell", RemoteAction.volumeCommand + " --get"]:
                guard step == .volume(nil), !volumeRead else { throw LinkError.command }
                volumeRead = true
                answer = try await read(client, args[1])
            case ["shell", "dumpsys audio | sed -n '/^- STREAM_MUSIC:/,/^-/p'"]:
                guard case .volume = step, volumeRead || pendingKey == step else { throw LinkError.command }
                answer = try await read(client, args[1])
            case ["exec-out","uiautomator","dump","/dev/tty"]:
                guard observe else { throw LinkError.command }
                answer = try await read(client,"uiautomator dump /dev/tty")
            case ["shell", "dumpsys window displays | grep 'mCurrentFocus=Window' || { dumpsys window | grep mCurrentFocus; dumpsys activity activities | grep mResumedActivity; true; }"]:
                guard observe || step == .app else { throw LinkError.command }
                answer = try await read(client, args[1])
            default:
                guard pendingKey == nil, let command = step.keyCommand, args == ["shell", command] else {
                    throw LinkError.command
                }
                pendingKey = step
                answer = try await read(client, command)
            }
            guard ticket == generation else {throw CancellationError()}
            let accepted = answer.withUnsafeMutableBytes {FTReply(job,serial,$0.baseAddress,Int32($0.count))}
            guard accepted == 1 else {throw LinkError.command}
        }
        throw CancellationError()
    }

    func startIfRequested() async {
        guard !tapped, ProcessInfo.processInfo.environment["FIRETV_TEST"] == "navigation" else {return}
        tapped = true
        guard canSend(.connect) else { return }
        busy = true
        await run(.connect, test: true)
    }

    func canSend(_ action: RemoteAction) -> Bool {
        guard connected == (action != .connect) else { return false }
        return !busy || (sendingDirections && action.isDirection && directions.count < 4)
    }

    // Reserve the first tap synchronously so rapid taps cannot race to start two jobs.
    func submit(_ action: RemoteAction) {
        guard canSend(action) else { return }
        if busy {
            directions.append((action, .now + .milliseconds(800)))
            return
        }
        busy = true
        sendingDirections = action.isDirection
        let ticket = generation
        Task {
            guard ticket == generation else { return }
            await run(action, test: false)
        }
    }

    private func sendKeys(_ first: RemoteAction, to client: AdbConnection, ticket: Int) async throws {
        var action = first
        current = ""
        focus = ""
        while ticket == generation {
            watchdog(seconds: 5)
            message = "「\(action.label)」を送信中…"
            _ = try await perform(action, client, ticket)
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
                busy = false
                sendingDirections = false
                deadline?.cancel()
            }
        }
        do {
            if key == .connect {
                guard let address = IPv4Address(host) else {throw LinkError.address}
                let octets = Array(address.rawValue)
                guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
                    (octets[0] == 192 && octets[1] == 168) else {throw LinkError.address}
                let pair = try KeyPair.generate()
                let pub = try AndroidPubkey.encode(publicKey:pair.publicKey)
                fingerprint = Insecure.MD5.hash(data:pub).map{String(format:"%02X",$0)}.joined(separator:":")
                let client = AdbConnection(host:host,port:5555,keyPair:pair,api:30,deviceName:"FireTV-iPhone")
                link = client
                watchdog(seconds:180)
                report("テレビで一時的に接続を許可してください")
                guard try await client.connect(timeout:160),ticket == generation else {throw LinkError.connection}
                let data = try await read(client,"getprop ro.product.model")
                guard ticket == generation, String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == "AFTTOR001" else {throw LinkError.model}
                rememberHost()
                connected = true
                fingerprint = ""
                report("機種を確認しました")
            }
            guard let client = link, connected else {throw LinkError.connection}
            if case .volume(let target) = key {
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
            if [.mute, .volumeUp, .volumeDown].contains(key) { volume = nil }
            if key.keyCommand != nil {
                try await sendKeys(key, to: client, ticket: ticket)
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
                message = key == .connect ? "接続しました" : "前面アプリ：\(current)"
            }
        } catch {
            guard ticket == generation else {return}
            if case LinkError.volume = error, pendingKey == nil {
                message = LinkError.volume.localizedDescription
                return
            }
            disconnect(error as? LinkError ?? .connection)
        }
    }
}

struct Control: View {
    @StateObject private var tv = Television()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        RemotePanel(tv: tv) { action in
            tv.submit(action)
        }
        .task { await tv.startIfRequested() }
        .onChange(of: phase) { _, state in
            if state == .background { tv.disconnect() }
        }
    }
}

private struct RemotePanel: View {
    @ObservedObject var tv: Television
    let send: (RemoteAction) -> Void
    @State private var broadcast = false
    @State private var showVolume = false
    @AppStorage("volumeShortcut") private var shortcut = -1
    @FocusState private var editing: Bool

    private var state: String {
        if tv.failed { return "エラー・未接続" }
        if tv.connected { return "接続済み" }
        return tv.busy ? "接続中" : "未接続"
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                let wide = tv.connected && geometry.size.width >= 660
                let layout = wide
                    ? AnyLayout(HStackLayout(alignment: .center, spacing: 32))
                    : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    VStack(spacing: 12) {
                        header
                        Text(tv.message)
                            .font(.callout)
                            .foregroundStyle(tv.failed ? Color.orange : .secondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                            .accessibilityIdentifier("remote.status")
                        if tv.connected {
                            if wide {
                                details
                                broadcastKeys
                            }
                        } else {
                            connection
                        }
                    }
                    .frame(maxWidth: .infinity)
                    if !wide { Spacer(minLength: 0) }
                    if tv.connected {
                        keypad(wide: wide)
                    }
                }
                .padding(16)
                .frame(maxWidth: wide ? 880 : 440, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(red: 0.045, green: 0.08, blue: 0.13).ignoresSafeArea())
        .tint(.mint)
        .sheet(isPresented: $showVolume) {
            VolumePanel(tv: tv, shortcut: $shortcut, send: send)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: tv.connected) { _, _ in
            broadcast = false
            showVolume = false
        }
        .onChange(of: tv.message) { _, message in
            if !tv.busy || !tv.fingerprint.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Label("Fire TV", systemImage: "tv").font(.title.bold())
                HStack {
                    if tv.busy && !tv.connected { ProgressView().controlSize(.small).accessibilityHidden(true) }
                    Text(state).font(.subheadline.bold())
                }
                .foregroundStyle(tv.connected ? Color.mint : .secondary)
            }
            Spacer()
            if tv.connected {
                Button { send(.app) } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }
                .accessibilityLabel(RemoteAction.app.label)
                .disabled(tv.busy)
            }
            if tv.connected || tv.busy {
                Button(role: .destructive) {
                    tv.disconnect()
                } label: {
                    Text(tv.connected ? "切断" : "中止").frame(minWidth: 48, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("テレビのIPv4アドレス", text: $tv.host)
                .focused($editing)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospacedDigit())
                .disabled(tv.busy)
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
            if !tv.busy && !tv.history.isEmpty {
                Menu {
                    ForEach(tv.history, id: \.self) { address in
                        Button(address) { tv.host = address }
                    }
                    Divider()
                    Button("履歴をすべて削除", role: .destructive) { tv.clearHistory() }
                } label: {
                    Label("接続履歴", systemImage: "clock.arrow.circlepath")
                        .frame(minHeight: 44)
                }
            }
            if !tv.fingerprint.isEmpty {
                Text("接続鍵の指紋").font(.headline)
                Text(tv.fingerprint).font(.body.monospaced()).textSelection(.enabled)
                Text("テレビの指紋と一致したら「常に許可」は選ばずに許可してください。切断時に鍵を破棄します。")
                    .font(.footnote)
            } else if !tv.busy {
                Button {
                    editing = false
                    send(.connect)
                } label: {
                    Text(RemoteAction.connect.label).font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(tv.host.isEmpty)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("前面アプリ").font(.headline)
            Text(tv.current.isEmpty ? "更新ボタンで確認" : tv.current)
                .font(.callout.monospaced())
            if !tv.focus.isEmpty { Text(tv.focus).font(.footnote) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }

    private var broadcastKeys: some View {
        VStack(spacing: 8) {
            HStack {
                key(.tv)
                key(.guide)
            }
            HStack {
                key(.channelDown)
                key(.channelUp)
            }
            HStack {
                key(.terrestrial)
                key(.bs)
                key(.cs)
            }
            HStack {
                key(.info)
                key(.captions)
                key(.audio)
            }
        }
    }

    private func keypad(wide: Bool) -> some View {
        VStack(spacing: 10) {
            if !wide {
                Picker("操作パネル", selection: $broadcast) {
                    Text("リモコン").tag(false)
                    Text("テレビ放送").tag(true)
                }
                .pickerStyle(.segmented)
            }
            if broadcast && !wide {
                broadcastKeys
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        key(.menu, "line.3.horizontal")
                        key(.up, "chevron.up")
                        key(.mute, "speaker.slash.fill")
                    }
                    GridRow {
                        key(.left, "chevron.left")
                        key(.select)
                        key(.right, "chevron.right")
                    }
                    GridRow {
                        key(.back, "arrow.uturn.backward")
                        key(.down, "chevron.down")
                        key(.home, "house.fill")
                    }
                }
            }
            HStack {
                key(.rewind, "backward.fill")
                key(.playPause, "playpause.fill")
                key(.stop, "stop.fill")
                key(.fastForward, "forward.fill")
            }
            HStack {
                key(.volumeDown, "speaker.minus.fill")
                Button {
                    showVolume = true
                    send(.volume(nil))
                } label: {
                    Label("音量", systemImage: "slider.horizontal.3")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 48)
                }
                .disabled(tv.busy)
                if shortcut >= 0 {
                    Button { send(.volume(shortcut)) } label: {
                        Text("★ \(shortcut)").bold().frame(maxWidth: .infinity, minHeight: 48)
                            .background(.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 18))
                    }
                    .disabled(tv.busy)
                    .accessibilityLabel("音量を\(shortcut)に設定")
                }
                key(.volumeUp, "speaker.plus.fill")
            }
        }
        .frame(maxWidth: 360)
    }

    private func key(_ action: RemoteAction, _ icon: String? = nil) -> some View {
        let primary = action.isDirection || action == .select
        return Button {
            send(action)
        } label: {
            Group {
                if let icon {
                    Image(systemName: icon).font(.title2.bold())
                } else {
                    Text(action.label).font(primary ? .title3.bold() : .subheadline.bold())
                }
            }
            .frame(maxWidth: .infinity, minHeight: primary ? 64 : 48)
            .foregroundStyle(action == .select ? Color.black : .white)
            .background(action == .select ? Color.mint : .white.opacity(primary ? 0.17 : 0.085),
                        in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tv.canSend(action))
        .opacity(tv.canSend(action) ? 1 : 0.6)
        .accessibilityLabel(action.label)
        .accessibilityIdentifier("remote.\(action.rawValue)")
        .accessibilityHint(action == .select ? "テレビで選択先を確認してから実行してください" : "")
    }
}

@MainActor private func remotePreview(connected: Bool = false, busy: Bool = false, failed: Bool = false) -> some View {
    let tv = Television(host: "")
    tv.connected = connected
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
        tv.message = "テレビで一時的に接続を許可してください"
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
        #if os(macOS)
        .frame(width: 400, height: 440)
        #endif
    }
}
