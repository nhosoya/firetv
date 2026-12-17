// Run from apps/apple after building FireTVCore.xcframework. See README.md.
import Foundation
import FireTVCore

@main enum RemoteActionTests {
    static func main() async throws {
        let player = "com.panasonic.dtv.recordinglist"
        precondition(RemoteAction.isRecordingPlayer(package: player, activity: ".PlayerActivity"))
        precondition(RemoteAction.isRecordingPlayer(package: player, activity: player + ".PlayerActivity"))
        precondition(!RemoteAction.isRecordingPlayer(package: player, activity: ".RecordingListActivity"))
        precondition(!RemoteAction.isRecordingPlayer(package: "other", activity: ".PlayerActivity"))
        precondition(!RemoteAction.isRecordingPlayer(package: nil, activity: nil))
        precondition(RemoteAction.speed13.requiresRecording && RemoteAction.skip30.requiresRecording)
        precondition(RemoteAction.chapterPrev.requiresRecording && RemoteAction.chapterNext.requiresRecording)
        precondition(RemoteAction.chapterPrev.keyCommand == "input keyevent KEYCODE_MEDIA_PREV_CHAPTER")
        precondition(RemoteAction.chapterNext.keyCommand == "input keyevent KEYCODE_MEDIA_NEXT_CHAPTER")
        precondition(RemoteAction.previous.keyCommand == "input keyevent 88")
        precondition(RemoteAction.next.keyCommand == "input keyevent 87")
        let keys: [RemoteAction] = [.up, .down, .left, .right, .select, .home, .menu, .back,
                                    .volumeUp, .volumeDown, .mute, .playPause, .stop, .rewind, .fastForward,
                                    .chapterPrev, .chapterNext,
                                    .satellite4K, .quickSettings, .speed13, .skip30,
                                    .guide, .blue, .red, .green, .yellow, .input, .data,
                                    .previous, .next, .skipBackward, .skipForward]
        let numbers = RemoteNumber.allCases.map(RemoteAction.number)
        precondition(numbers.map(\.keyCommand) == [8,9,10,11,12,13,14,15,16,7,227,228].map { "input keyevent \($0)" })
        let actions = keys + numbers + TVApp.allCases.map(RemoteAction.launch)
        precondition(Set(actions.map(\.rawValue)).count == actions.count)
        for action in actions { try await check(action) }
        print("Verified \(actions.count) remote commands against FireTVCore")
    }

    // Feed only synthetic responses. Never open a connection or execute a shell.
    static func check(_ action: RemoteAction) async throws {
        let tokens = try JSONEncoder().encode([action.rawValue])
        var input = Array(String(decoding: tokens, as: UTF8.self).utf8CString)
        var level = Array("none".utf8CString)
        let job = FTStart(&input, &level, 3000)
        precondition(job != 0)
        defer { FTRelease(job) }
        var requests = [[String]]()
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            guard let raw = FTPoll(job) else {
                try await Task.sleep(for: .milliseconds(2))
                continue
            }
            let data = Data(bytes: raw, count: strlen(raw))
            free(raw)
            let event = try JSONDecoder().decode(Event.self, from: data)
            if let result = event.result {
                precondition(result.ok && result.steps?.first?.delivery == "sent", action.label)
                precondition(requests == [["get-state"], ["shell", action.keyCommand!]], action.label)
                return
            }
            guard let id = event.id, let args = event.args else { fatalError(action.label) }
            requests.append(args)
            var reply = args == ["get-state"] ? Data("device".utf8) : Data()
            let accepted = reply.withUnsafeMutableBytes { FTReply(job, id, $0.baseAddress, Int32($0.count)) }
            precondition(accepted == 1)
        }
        fatalError(action.label)
    }
}
