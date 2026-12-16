import Foundation

enum VIERATuner {
    // Limit the response to active sessions. The full input map lists every
    // supported band, even when no one is watching it.
    static let query = """
        pidof com.panasonic.dtv.livetv; \
        dumpsys tv_input | sed -n '/sessionStateMap:/,/mainSessionToken:/p' | \
        grep -E '^[[:space:]]*(sessionStateMap|inputId|callingPid|session|mainSessionToken):'; \
        dumpsys window displays | grep 'mCurrentFocus=Window'
        """

    static func isWatchingTerrestrial(_ response: Data) -> Bool {
        let lines = String(decoding: response, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count >= 7, let pid = Int(lines[0]), pid > 0,
              lines[1].hasPrefix("sessionStateMap:"),
              lines[lines.count - 2].hasPrefix("mainSessionToken:"),
              let focus = lines.last, focus.hasPrefix("mCurrentFocus=Window{"),
              focus.hasSuffix(" u0 com.panasonic.dtv.livetv/com.panasonic.dtv.livetv.MainActivity}") ||
              focus.hasSuffix(" u0 com.panasonic.dtv.livetv/.MainActivity}") else { return false }

        // A second process may own a concurrent tuner. Require at least one
        // live session owned by the foreground player, with no conflicting band.
        let fields = lines.dropFirst(2).dropLast(2)
        guard fields.count.isMultiple(of: 3) else { return false }
        var matched = false
        for index in stride(from: fields.startIndex, to: fields.endIndex, by: 3) {
            guard fields[index].hasPrefix("inputId: "),
                  fields[index + 1].hasPrefix("callingPid: "),
                  let owner = Int(fields[index + 1].dropFirst("callingPid: ".count)),
                  fields[index + 2].hasPrefix("session: ") else { return false }
            guard owner == pid else { continue }
            guard fields[index] == "inputId: com.panasonic.dtv.tis/.ProtonTDInputService",
                  fields[index + 2].hasPrefix("session: android.media.tv.ITvInputSession$Stub$Proxy@") else {
                return false
            }
            matched = true
        }
        return matched
    }
}
