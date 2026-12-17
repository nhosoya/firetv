import Foundation

enum TVApp: String, CaseIterable {
    case primevideo, netflix, tver, unext, hulu, abema, disneyplus, youtube, recordings, myviera

    // Only these exact components may be launched, even if the Go aliases change.
    var target: (name: String, component: String) {
        switch self {
        case .primevideo: ("Prime Video", "com.amazon.firebat/com.amazon.pyrocore.IgnitionActivity")
        case .netflix: ("Netflix", "com.netflix.ninja/.MainActivity")
        case .tver: ("TVer", "jp.co.tver.tvapp/.tver.ui.splash.TVerSplashActivity")
        case .unext: ("U-NEXT", "jp.unext.fire.player/jp.co.unext.app.MainActivity")
        case .hulu: ("Hulu", "jp.happyon.android/.HomeActivity")
        case .abema: ("ABEMA", "tv.abema/.components.activity.LauncherActivity")
        case .disneyplus: ("Disney+", "com.disney.disneyplus/com.bamtechmedia.dominguez.main.MainActivity")
        case .youtube: ("YouTube", "com.amazon.firetv.youtube/dev.cobalt.app.MainActivity")
        case .recordings: ("録画一覧", "com.panasonic.dtv.recordinglist/.RecordingListActivity")
        case .myviera: ("マイビエラ", "com.panasonic.dtv.market.myviera/.MainActivity")
        }
    }
}

enum RemoteNumber: Int, CaseIterable {
    case one = 1, two, three, four, five, six, seven, eight, nine, ten, eleven, twelve

    var code: Int {
        switch self {
        case .ten: 7
        case .eleven: 227
        case .twelve: 228
        default: rawValue + 7
        }
    }
}

enum RemoteAction: Equatable {
    case connect, app, up, down, left, right, select, back, home

    case wake, sleep
    case volumeUp, volumeDown, mute
    case playPause, stop, rewind, fastForward
    case menu, guide, tv, channelUp, channelDown
    case terrestrial, bs, cs, info, captions, audio

    case satellite4K, quickSettings, speed13, skip30, chapterPrev, chapterNext
    case input, data, blue, red, green, yellow, previous, next, skipBackward, skipForward
    case number(RemoteNumber), launch(TVApp)
    case volume(Int?)
    case tune(Listing)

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
        case .wake: ("電源を入れる", 224, "power:on")
        case .sleep: ("スリープにする", 223, "power:off")
        case .volumeUp: ("音量を上げる", 24, "volume_up")
        case .volumeDown: ("音量を下げる", 25, "volume_down")
        case .mute: ("消音・解除", 164, "mute")
        case .playPause: ("再生・一時停止", 85, "play_pause")
        case .stop: ("停止", 86, "stop")
        case .rewind: ("早戻し", 89, "rewind")
        case .fastForward: ("早送り", 90, "fast_forward")
        case .menu: ("メニュー", 82, "menu")
        case .guide: ("番組表", nil, "epg")
        case .tv: ("テレビ放送", 170, "tv")
        case .channelUp: ("チャンネル＋", 166, "channel_up")
        case .channelDown: ("チャンネル−", 167, "channel_down")
        case .terrestrial: ("地デジ", 236, "terrestrial")
        case .bs: ("BS", 238, "bs")
        case .cs: ("CS", 239, "cs")
        case .info: ("画面表示", 165, "info")
        case .captions: ("字幕", 175, "captions")
        case .audio: ("音声切替", 222, "audio_track")
        case .satellite4K: ("4K", 237, "satellite_4k")
        case .quickSettings: ("クイック設定", 176, "quick_settings")
        case .speed13: ("1.3倍再生", 126, "play")
        case .chapterPrev: ("チャプター先頭に戻る", nil, "chapter_prev")
        case .chapterNext: ("次のチャプター", nil, "chapter_next")
        case .skip30: ("30秒送り", nil, "skip_30")
        case .input: ("入力切換", 178, "input")
        case .data: ("d データ", 230, "data")
        case .blue: ("青", 186, "blue")
        case .red: ("赤", 183, "red")
        case .green: ("緑", 184, "green")
        case .yellow: ("黄", 185, "yellow")
        case .previous: ("前の項目", 88, "previous")
        case .next: ("次の項目", 87, "next")
        case .skipBackward: ("時間戻し", 273, "skip_backward")
        case .skipForward: ("時間送り", 272, "skip_forward")
        case .number(let n): (n == .ten ? "10/0" : String(n.rawValue), n.code, "channel:\(n.rawValue)")
        case .launch(let app): (app.target.name, nil, "launch:\(app.rawValue)")
        case .tune(let show):
            (show.station.source.name, show.station.rawValue + 7, "channel:\(show.station.rawValue)")
        case .volume(let value):
            if let value { ("音量 \(value)", nil, "volume:\(value)") }
            else { ("音量を確認", nil, "volume") }
        }
    }

    var rawValue: String { definition.token }
    var label: String { definition.label }
    static let volumeCommand = "cmd media_session volume --stream 3"
    var requiresRecording: Bool { self == .speed13 || self == .skip30 || self == .chapterPrev || self == .chapterNext }

    static func isRecordingPlayer(package: String?, activity: String?) -> Bool {
        let player = "com.panasonic.dtv.recordinglist"
        return package == player && (activity == ".PlayerActivity" || activity == player + ".PlayerActivity")
    }

    var keyCommand: String? {
        if self == .chapterPrev { return "input keyevent KEYCODE_MEDIA_PREV_CHAPTER" }
        if self == .chapterNext { return "input keyevent KEYCODE_MEDIA_NEXT_CHAPTER" }
        if self == .skip30 { return "input keyevent KEYCODE_MEDIA_PEEK_CHAPTER" }
        if case .volume(let value?) = self {
            return "\(Self.volumeCommand) --set \(value) --get"
        }
        if self == .guide {
            return "am start -a android.intent.action.VIEW -d livetv://showEpg -p com.amazon.tv.livetv"
        }
        if case .launch(let app) = self {
            return "am start -n \(app.target.component)"
        }
        return definition.code.map { "input keyevent \($0)" }
    }

}
