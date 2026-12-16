import Foundation

// Only locally defined stations can produce remote commands. XML supplies listings only.
enum TokyoStation: Int, CaseIterable, Sendable {
    case nhk = 1, education = 2, ntv = 4, asahi, tbs, tokyo, fuji, mx

    var source: (id: String, name: String) {
        switch self {
        case .nhk: ("10758", "NHK東京 総合")
        case .education: ("10810", "NHK東京 教育")
        case .ntv: ("10752", "日本テレビ")
        case .asahi: ("10805", "テレビ朝日")
        case .tbs: ("10693", "TBS")
        case .tokyo: ("10736", "テレビ東京")
        case .fuji: ("10816", "フジテレビ")
        case .mx: ("10769", "TOKYO MX")
        }
    }
}

struct Listing: Equatable, Sendable {
    let station: TokyoStation
    let title: String
    let start: Date
    let end: Date

    func live(at date: Date) -> Bool { start <= date && date < end }
}

enum GuideError: Error {
    case inconsistentClock
}

enum GuideTime {
    static let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    static func display(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: tokyo, calendar: Calendar(identifier: .gregorian)))
    }

    // EPG.pw has labelled UTC+8 wall times as +0000 in its Japan feed.
    // Never shift an already correct feed. Require independent reference shows
    // and refuse ambiguous data instead of guessing which channel is live.
    static func normalized(_ listings: [Listing]) throws -> [Listing] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        var correct = Set<String>()
        var shifted = Set<String>()
        for show in listings {
            let title = show.title.precomposedStringWithCompatibilityMapping
            let reference: String
            let expected: Int
            switch show.station {
            case .nhk where title.hasPrefix("NHKニュース7"):
                (reference, expected) = ("news7", 19 * 60)
            case .education where title.hasPrefix("Eテレ0655"):
                (reference, expected) = ("0655", 6 * 60 + 55)
            case .education where title.hasPrefix("Eテレ2355"):
                (reference, expected) = ("2355", 23 * 60 + 55)
            case .asahi where title.hasPrefix("徹子の部屋"):
                (reference, expected) = ("tetsuko", 13 * 60)
            case .tokyo where title.hasPrefix("おはスタ"):
                (reference, expected) = ("ohasuta", 7 * 60 + 5)
            default: continue
            }
            let minutes = calendar.component(.hour, from: show.start) * 60 + calendar.component(.minute, from: show.start)
            if minutes == expected { correct.insert(reference) }
            if minutes == (expected + 8 * 60) % 1440 { shifted.insert(reference) }
        }
        if correct.count >= 2, shifted.isEmpty { return listings }
        guard shifted.count >= 2, correct.isEmpty else { throw GuideError.inconsistentClock }
        let adjustment: TimeInterval = -8 * 3600
        return listings.map {
            Listing(station: $0.station, title: $0.title,
                    start: $0.start + adjustment, end: $0.end + adjustment)
        }
    }
}

final class GuideXML: NSObject, XMLParserDelegate {
    private let stations = Dictionary(uniqueKeysWithValues: TokyoStation.allCases.map { ($0.source.id, $0) })
    private var verified = [String: TokyoStation]()
    private var channel: String?
    private var slot: (station: TokyoStation, start: Date, end: Date)?
    private var text: String?
    private var listings = [Listing]()
    private let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        clock.dateFormat = "yyyyMMddHHmmss Z"
        return clock
    }()

    static func parseEPGPW(_ data: Data) throws -> [Listing] {
        try GuideTime.normalized(parse(data))
    }

    static func parse(_ data: Data) throws -> [Listing] {
        guard data.count <= 32_000_000, data.range(of: Data("<!DOCTYPE".utf8)) == nil else {
            throw URLError(.cannotParseResponse)
        }
        let reader = GuideXML()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.listings.isEmpty else { throw URLError(.cannotParseResponse) }
        return reader.listings.sorted { $0.start < $1.start }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "channel":
            channel = attributes["id"]
        case "display-name" where channel != nil:
            text = ""
        case "programme":
            slot = nil
            guard let station = verified[attributes["channel"] ?? ""],
                  let start = clock.date(from: attributes["start"] ?? ""),
                  let end = clock.date(from: attributes["stop"] ?? ""), end > start else { return }
            slot = (station, start, end)
        case "title" where slot != nil:
            text = ""
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let count = text?.utf8.count, count < 1024 { text?.append(contentsOf: string.prefix(256)) }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "display-name":
            let normalized = text?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if let channel, let station = stations[channel], station.source.name == normalized {
                verified[channel] = station
            }
            text = nil
        case "channel": channel = nil
        case "title":
            if let slot, let title = text?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                listings.append(Listing(station: slot.station, title: title, start: slot.start, end: slot.end))
                self.slot = nil
            }
            text = nil
        case "programme": slot = nil
        default: break
        }
    }
}
