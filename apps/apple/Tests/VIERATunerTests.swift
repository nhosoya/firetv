// From apps/apple: xcrun swiftc -swift-version 6 App/VIERATuner.swift Tests/VIERATunerTests.swift -o /tmp/VIERATunerTests
import Foundation

@main enum VIERATunerTests {
    static func session(_ band: String, owner: Int = 42) -> String {
        """
          inputId: com.panasonic.dtv.tis/.Proton\(band)InputService
          callingPid: \(owner)
          session: android.media.tv.ITvInputSession$Stub$Proxy@abc
        """
    }

    static func sample(_ sessions: [String], foreground: String = "com.panasonic.dtv.livetv/.MainActivity") -> Data {
        Data("""
        42
        sessionStateMap: ITvInputSession -> SessionState
        \(sessions.joined(separator: "\n"))
        mainSessionToken: null
        mCurrentFocus=Window{abc u0 \(foreground)}
        """.utf8)
    }

    static func main() {
        let td = session("TD")
        let bs = session("BS")
        let other = session("TD", owner: 99)
        let full = "com.panasonic.dtv.livetv/com.panasonic.dtv.livetv.MainActivity"
        precondition(VIERATuner.isWatchingTerrestrial(sample([td])))
        precondition(VIERATuner.isWatchingTerrestrial(sample([other, td], foreground: full)))
        for band in ["BS", "CS", "BS4K", "CS4K", "IPTV", "Unknown"] {
            precondition(!VIERATuner.isWatchingTerrestrial(sample([other, session(band)])))
        }
        for invalid in [
            Data(), sample([]), sample([other]), sample([td, bs]), sample([bs, td]),
            sample([td], foreground: "other/.MainActivity"),
            sample([td], foreground: "com.panasonic.dtv.livetv/.SettingsActivity"),
            sample([td.replacingOccurrences(of: "android.media.tv.ITvInputSession$Stub$Proxy@abc", with: "null")]),
            sample([td]).dropLast(), Data("Permission denied".utf8)
        ] {
            precondition(!VIERATuner.isWatchingTerrestrial(invalid))
        }
        print("PASS VIERA terrestrial input, other bands, ambiguous sessions, overlays and missing data")
    }
}
