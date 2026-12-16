// From apps/apple: xcrun swiftc -swift-version 6 App/ProgramGuide.swift Tests/GuideTimeTests.swift -o /tmp/GuideTimeTests
import Foundation

@main
enum GuideTimeTests {
    // Synthetic schedules for the same broadcast instants in different XMLTV encodings.
    private static func feed(offset: String, news: String, evening: String, late: String) -> Data {
        Data("""
        <tv>
          <channel id="10758"><display-name>NHK東京　総合</display-name></channel>
          <channel id="10810"><display-name>NHK東京　教育</display-name></channel>
          <channel id="10693"><display-name>TBS</display-name></channel>
          <programme channel="10758" start="20261216\(news)0000 \(offset)" stop="20261216\(news)3000 \(offset)">
            <title>ＮＨＫニュース７[字]</title>
          </programme>
          <programme channel="10810" start="20261216\(evening)5500 \(offset)" stop="\(late) \(offset)">
            <title>Ｅテレ２３５５ 水曜日</title>
          </programme>
          <programme channel="10693" start="20261216\(evening)0000 \(offset)" stop="\(late) \(offset)">
            <title>夜のテスト番組</title>
          </programme>
        </tv>
        """.utf8)
    }

    static func main() throws {
        let shifted = feed(offset: "+0000", news: "18", evening: "22", late: "20261216230000")
        let utc = feed(offset: "+0000", news: "10", evening: "14", late: "20261216150000")
        let jst = feed(offset: "+0900", news: "19", evening: "23", late: "20261217000000")
        let corrected = try GuideXML.parseEPGPW(shifted)
        let normal = try GuideXML.parseEPGPW(utc)
        let local = try GuideXML.parseEPGPW(jst)
        precondition(corrected == normal && normal == local && corrected.count == 3)
        let live = corrected[1]
        let start = try Date("2026-12-16T14:00:00Z", strategy: .iso8601)
        precondition(live.station == .tbs && live.start == start && live.end == start + 3600)
        precondition(GuideTime.display(start) == "23:00" && GuideTime.display(live.end) == "00:00")
        precondition(!live.live(at: start - 1) && live.live(at: start))
        precondition(live.live(at: start + 3599) && !live.live(at: start + 3600))
        let mixed = feed(offset: "+0000", news: "10", evening: "22", late: "20261216230000")
        for input in [mixed, feed(offset: "+0000", news: "11", evening: "22", late: "20261216230000")] {
            do {
                _ = try GuideXML.parseEPGPW(input)
                preconditionFailure("Ambiguous schedule accepted")
            } catch GuideError.inconsistentClock {}
        }
        print("PASS \(TimeZone.current.identifier) — shifted, UTC, JST, midnight, ambiguous timestamps")
    }
}
