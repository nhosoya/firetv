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
    case address, model, command, timeout, connection
    var errorDescription: String? {
        switch self {
        case .address: "テレビのプライベートIPv4アドレスを確認してください"
        case .model: "対象のテレビと機種が一致しません"
        case .command: "操作結果を確認できませんでした。自動再送はしません"
        case .timeout: "接続または応答がタイムアウトしました"
        case .connection: "テレビと接続できません。Wi-Fiと接続許可を確認してください"
        }
    }
}

@MainActor final class Television: ObservableObject {
    @Published var host = ProcessInfo.processInfo.environment["FIRETV_HOST"] ?? ""
    @Published var message = "同じWi-Fiのテレビに接続してください"
    @Published var fingerprint = ""
    @Published var current = ""
    @Published var focus = ""
    @Published var connected = false
    @Published var busy = false
    private var link: AdbConnection?
    private var generation = 0
    private var deadline: Task<Void,Never>?
    private var tapped = false

    func report(_ message: String) {
        self.message = message
        print("FireTV: \(message)")
        fflush(nil)
    }

    func disconnect() {
        generation += 1
        deadline?.cancel()
        if let old = link {Task {await old.close()}}
        link = nil
        connected = false
        busy = false
        current = ""
        focus = ""
        fingerprint = ""
        report("未接続")
    }

    func watchdog(seconds: Int) {
        deadline?.cancel()
        deadline = Task {
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            disconnect()
            report(LinkError.timeout.localizedDescription)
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

    private func perform(_ tokens: [String], _ client: AdbConnection, _ ticket: Int) async throws -> Event.Result {
        var bytes = Array(String(decoding:try JSONEncoder().encode(tokens),as:UTF8.self).utf8CString)
        var level = Array("none".utf8CString)
        let job = FTStart(&bytes,&level,20000)
        guard job != 0 else {throw LinkError.command}
        defer {FTRelease(job)}
        var previous: Int32 = 0
        while ticket == generation {
            try Task.checkCancellation()
            guard let raw = FTPoll(job) else {try await Task.sleep(for:.milliseconds(10));continue}
            let data = Data(bytes:raw,count:strlen(raw))
            free(raw)
            let event = try JSONDecoder().decode(Event.self,from:data)
            if let result = event.result {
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
            case ["exec-out","uiautomator","dump","/dev/tty"]:
                answer = try await read(client,"uiautomator dump /dev/tty")
            default:
                guard args.count == 2, args[0] == "shell",
                    args[1].hasPrefix("dumpsys window ") || ["input keyevent 3","input keyevent 21","input keyevent 22"].contains(args[1])
                else {throw LinkError.command}
                answer = try await read(client,args[1])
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
        await execute("connect", test:true)
    }

    func execute(_ key: String, test: Bool = false) async {
        guard !busy else {return}
        busy = true
        let ticket = generation
        defer { if ticket == generation {busy = false;deadline?.cancel()} }
        do {
            if key == "connect" {
                guard let address = IPv4Address(host) else {throw LinkError.address}
                let octets = Array(address.rawValue)
                guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
                    (octets[0] == 192 && octets[1] == 168) else {throw LinkError.address}
                let pair = try KeyPair.generate()
                let pub = try AndroidPubkey.encode(publicKey:pair.publicKey)
                fingerprint = Insecure.MD5.hash(data:pub).map{String(format:"%02X",$0)}.joined(separator:":")
                print("Fingerprint \(fingerprint)")
                let client = AdbConnection(host:host,port:5555,keyPair:pair,api:30,deviceName:"FireTV-iPhone")
                link = client
                watchdog(seconds:180)
                report("テレビで一時的に接続を許可してください")
                guard try await client.connect(timeout:160),ticket == generation else {throw LinkError.connection}
                let data = try await read(client,"getprop ro.product.model")
                guard ticket == generation, String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == "AFTTOR001" else {throw LinkError.model}
                connected = true
                fingerprint = ""
                report("機種を確認しました")
            }
            guard let client = link, connected else {throw LinkError.connection}
            let keys = test ? ["app","home","right","left"] : [key == "connect" ? "app" : key]
            for step in keys {
                guard generation == ticket else {return}
                watchdog(seconds:22)
                let moved = step != "app"
                let tokens = moved ? [step, step == "home" ? "wait:2" : "wait:0.5","app","focus"] : ["app"]
                let r = try await perform(tokens,client,ticket)
                guard let pkg = r.steps?.compactMap({$0.package}).last else {throw LinkError.command}
                current = pkg
                let item = r.steps?.last?.focus
                focus = [item?["text"]?.value,item?["id"]?.value,item?["bounds"]?.value].compactMap{$0}.joined(separator:" ")
                report("\(step) · \(pkg)")
                if moved {
                    print("focus \(item?["id"]?.value ?? "-") \(item?["bounds"]?.value ?? "-")")
                    fflush(nil)
                    if test && pkg != "com.amazon.tv.launcher" {throw LinkError.command}
                }
            }
            report(test ? "実機テスト完了" : "更新しました")
        } catch {
            guard ticket == generation else {return}
            disconnect()
            report((error as? LinkError ?? .connection).localizedDescription)
        }
    }
}

struct Control: View {
    @StateObject private var tv = Television()
    @Environment(\.scenePhase) private var phase
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Label("Fire TV",systemImage:"tv").font(.largeTitle.bold())
                Text(tv.connected ? "VIERA  •  接続済み" : "VIERA  •  未接続").foregroundStyle(.mint)
                if !tv.connected {
                    TextField("テレビのIPv4アドレス",text:$tv.host)
                        .textFieldStyle(.roundedBorder).disabled(tv.busy)
                    Button("接続する") {Task {await tv.execute("connect")}}
                        .buttonStyle(.borderedProminent).disabled(tv.busy || tv.host.isEmpty)
                }
                if tv.busy {ProgressView()}
                Text(tv.message).font(.headline)
                if !tv.fingerprint.isEmpty {
                    Text(tv.fingerprint).font(.system(.body,design:.monospaced))
                    Text("指紋が一致した場合のみ許可してください。鍵は今回の接続だけで使います。").font(.footnote)
                }
                if tv.connected {
                    VStack(alignment:.leading,spacing:10) {
                        Text("前面アプリ").foregroundStyle(.secondary)
                        Text(tv.current).font(.body.monospaced())
                        Text(tv.focus).font(.caption)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding().background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
                    HStack {
                        ForEach(["left","home","right"],id:\.self) { key in
                            Button {Task {await tv.execute(key)}} label: {
                                Image(systemName:key == "home" ? "house" : "chevron."+key).frame(maxWidth:.infinity,minHeight:48)
                            }.accessibilityLabel(key)
                        }
                    }.buttonStyle(.bordered).disabled(tv.busy)
                    Button("前面アプリを更新") {Task {await tv.execute("app")}}.disabled(tv.busy)
                }
                if tv.connected || tv.busy {Button("切断",role:.destructive) {tv.disconnect()}}
            }.padding(24).frame(maxWidth:520)
        }.task {await tv.startIfRequested()}
        .onChange(of:phase) {_, state in if state == .background {tv.disconnect()} }
    }
}
