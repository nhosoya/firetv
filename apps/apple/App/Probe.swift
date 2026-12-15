import Foundation
import FireTVCore

enum Field: Decodable {
    case text(String), flag(Bool)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {self = .text(s)}
        else {self = .flag(try c.decode(Bool.self))}
    }
    var value: String { if case let .text(s) = self {return s}; return "" }
}
struct Event: Decodable {
    struct Result: Decodable {
        struct Step: Decodable { let delivery: String?; let package: String?; let activity: String?; let focus: [String:Field]?; let ui_package: String? }
        struct Final: Decodable {
            struct UI: Decodable { let broadcast: [String:String] }
            struct Image: Decodable { let path: String; let bytes: Int }
            let ui: UI?
            let image: Image?
            let image_error: String?
        }
        let ok: Bool
        let steps: [Step]?
        let final: Final?
        let error: String?
    }
    let id: Int32?
    let args: [String]?
    let result: Result?
}


enum Scenario: String, CaseIterable {
    case normal = "選局と番組名の読み取り"
    case noImage = "画像なしで番組情報を取得"
    case binary = "PNG のバイナリ転送"
    case invalid = "不正な選局を送信前に拒否"
    case failure = "通信失敗時に再送せず停止"
    case timeout = "応答待ちのタイムアウト"
    case cancel = "処理中のキャンセル"
}

enum Lab {
    static let png = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    static let xml = #"<hierarchy><node package="lab" resource-id="lab:id/channels_display_name" text="テスト放送"/><node resource-id="lab:id/programs_title" text="朝の街を歩く"/></hierarchy>"#
    static func test(_ mode: Scenario) async throws -> Bool {
        let tokens = mode == .invalid ? ["tv","channel:99"] : ["tv","channel:6"]
        var input = Array(String(decoding:try JSONEncoder().encode(tokens),as:UTF8.self).utf8CString)
        var level = Array("inspect".utf8CString)
        let job = FTStart(&input, &level, mode == .timeout ? 400 : 5000)
        guard job != 0 else {return false}
        defer { FTRelease(job) }
        let limit = ContinuousClock.now + .seconds(7)
        var requests = [[String]]()
        var lastSerial: Int32 = 0
        while ContinuousClock.now < limit {
            try Task.checkCancellation()
            guard let raw = FTPoll(job) else {
                try await Task.sleep(for:.milliseconds(5))
                continue
            }
            let data = Data(bytes:raw,count:strlen(raw))
            free(raw)
            let event = try JSONDecoder().decode(Event.self,from:data)
            if let result = event.result {
                let file = result.final?.image
                defer { if let file {try? FileManager.default.removeItem(atPath:file.path)} }
                let unknown = result.steps?.last?.delivery == "unknown"
                switch mode {
                case .invalid: return !result.ok && requests.isEmpty && result.error != nil
                case .failure: return !result.ok && unknown && requests.count == 2
                case .timeout, .cancel:
                    let reason = mode == .timeout ? "deadline exceeded" : "canceled"
                    return !result.ok && unknown && requests.count == 2 && result.error?.contains(reason) == true
                default:
                    guard result.ok, requests.count == 6,
                          result.steps?.compactMap(\.delivery) == ["sent","sent"],
                          requests[1].last == "input keyevent 170", requests[2].last == "input keyevent 13"
                    else {return false}
                    if mode == .binary {
                        guard let file, file.bytes == png.count else {return false}
                        return try Data(contentsOf:URL(fileURLWithPath:file.path)) == png
                    }
                    if mode == .noImage {return file == nil && result.final?.image_error == "zero_bytes" && result.final?.ui?.broadcast["station"] == "テスト放送"}
                    return result.final?.ui?.broadcast["title"] == "朝の街を歩く"
                }
            }
            guard let args = event.args, let serial = event.id else {return false}
            // Deliberately withhold the reply to the first simulated key.
            if serial == lastSerial {
                try await Task.sleep(for:.milliseconds(5))
                continue
            }
            guard serial > lastSerial else {return false}
            lastSerial = serial
            requests.append(args)
            try await Task.sleep(for:.milliseconds(12))
            if requests.count == 2 && mode == .cancel {FTCancel(job);continue}
            if requests.count == 2 && mode == .timeout {continue}
            var reply: Data
            switch args {
            case ["get-state"]: reply = Data("device".utf8)
            case ["shell","input keyevent 170"], ["shell","input keyevent 13"]: reply = Data()
            case ["exec-out","uiautomator","dump","/dev/tty"]: reply = Data(xml.utf8)
            case ["exec-out","screencap","-p"]: reply = mode == .noImage ? Data() : png
            default:
                guard args.first == "shell",args.last?.hasPrefix("dumpsys window") == true else {return false}
                reply = Data("mCurrentFocus=Window{123 u0 lab/.MainActivity}".utf8)
            }
            let accepted = reply.withUnsafeMutableBytes { buffer in
                FTReply(job,serial,buffer.baseAddress,mode == .failure && requests.count == 2 ? -1 : Int32(buffer.count))
            }
            if accepted != 1 {return false}
        }
        return false
    }
}
