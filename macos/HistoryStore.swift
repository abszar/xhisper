import Foundation

// The dictation history written by xhisper.sh (JSON lines {time, text, app?}, 0600,
// trimmed to history-size). Shared by the overlay and the history window.

struct HistoryEntry: Equatable {
    let time: String
    let text: String
    /// Bundle id of the app the dictation went to; "" on old lines or when unknown.
    var app: String = ""

    /// Same entry with new text: an edit keeps its time and app, so the copy in
    /// memory stays equal to the line written back.
    func with(text: String) -> HistoryEntry { HistoryEntry(time: time, text: text, app: app) }
}

enum HistoryStore {
    static func defaultPath(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = env["XHISPER_HISTORY_FILE"], !p.isEmpty { return p }
        let state = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.local/state")
        return state + "/xhisper/history.jsonl"
    }

    static func parse(_ line: Substring) -> HistoryEntry? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let text = obj["text"] as? String, !text.isEmpty else { return nil }
        return HistoryEntry(time: obj["time"] as? String ?? "", text: text, app: obj["app"] as? String ?? "")
    }

    /// Newest first.
    static func load(_ path: String) -> [HistoryEntry] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return s.split(separator: "\n").compactMap(parse).reversed()
    }

    // MARK: Times (spec "History tab"). Clocks are 24 h HH:mm, English names,
    // not locale-templated. A stamp in the future (clock skew) is "now".

    /// A parser for those stamps. The shared one below is for the main
    /// thread; a load on another thread makes its own.
    static func makeParser() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f
    }

    private static let parser = makeParser()

    /// A history stamp (`%Y-%m-%dT%H:%M:%S%z`), nil when unreadable.
    static func date(_ stamp: String) -> Date? { parser.date(from: stamp) }

    private static func format(_ when: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = calendar.timeZone
        out.dateFormat = pattern
        return out.string(from: when)
    }

    /// The relative label under 6 h: `units` gives (under 1 min, minutes, hours).
    private static func relative(_ age: TimeInterval, _ units: (now: String, min: String, h: String)) -> String? {
        if age < 60 { return units.now }
        if age < 3600 { return "\(Int(age / 60)) \(units.min)" }
        if age < 6 * 3600 { return "\(Int(age / 3600)) \(units.h)" }
        return nil
    }

    /// 0 today (or in the future), 1 yesterday, else more.
    private static func daysAgo(_ when: Date, _ now: Date, _ calendar: Calendar) -> Int {
        if when >= now || calendar.isDate(when, inSameDayAs: now) { return 0 }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(when, inSameDayAs: y) { return 1 }
        return 2
    }

    /// A list row's time: "now" under 1 min, "N min" under 60 min, "N h" under
    /// 6 h, then "HH:mm". An unparsable stamp reads "".
    static func shortTime(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let when = date(stamp) else { return "" }
        return relative(now.timeIntervalSince(when), ("now", "min", "h")) ?? format(when, "HH:mm", calendar)
    }

    /// The right pane's time: "Just now", "N min ago", "N h ago" under 6 h
    /// (also across midnight), then "Today, 09:14", "Yesterday, 18:40",
    /// "Tue 8 Dec, 16:27". An unparsable stamp is returned as is.
    static func longTime(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let when = date(stamp) else { return stamp }
        if let r = relative(now.timeIntervalSince(when), ("Just now", "min ago", "h ago")) { return r }
        let clock = format(when, "HH:mm", calendar)
        switch daysAgo(when, now, calendar) {
        case 0: return "Today, " + clock
        case 1: return "Yesterday, " + clock
        default: return format(when, "EEE d MMM", calendar) + ", " + clock
        }
    }

    /// A list group's label: "Today", "Yesterday", then "Tuesday 8 December".
    /// A stamp in the future counts as today; an unparsable stamp reads "".
    static func dayLabel(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let when = date(stamp) else { return "" }
        switch daysAgo(when, now, calendar) {
        case 0: return "Today"
        case 1: return "Yesterday"
        default: return format(when, "EEEE d MMMM", calendar)
        }
    }

    // MARK: Text summaries

    /// A list row's text: the first non-empty line, trimmed, cut at `limit` characters.
    static func firstLine(_ text: String, limit: Int = 200) -> String {
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { return String(t.prefix(limit)) }
        }
        return ""
    }

    /// Words as xhisper.sh counts them for stats.jsonl: whitespace-separated
    /// tokens other than a lone "-", "*" or "•" (list markers). The separators
    /// are awk's (space, tab, newline), so both counts agree.
    static func wordCount(_ text: String) -> Int {
        text.components(separatedBy: CharacterSet(charactersIn: " \t\n"))
            .filter { !$0.isEmpty && $0 != "-" && $0 != "*" && $0 != "\u{2022}" }.count
    }

    /// The name shown for an app that gives none (no longer installed): the
    /// last non-empty part of its id, split at dots and commas
    /// ("com.example.gone" -> "gone", Linux's "google-chrome,Google-chrome" ->
    /// "Google-chrome"). The one rule, for History and Stats alike.
    static func fallbackAppName(_ bundleID: String) -> String {
        bundleID.split(whereSeparator: { $0 == "." || $0 == "," }).last.map(String.init) ?? bundleID
    }

    /// "1 word", "N words".
    static func wordsLabel(_ n: Int) -> String { n == 1 ? "1 word" : "\(n) words" }

    /// One display line of an entry: `bullet` is "•" or "N." when the line is a list item.
    struct DisplayLine: Equatable {
        let bullet: String?
        let text: String
    }

    /// Splits stored text into display lines for the list (design A9 "Lists"): "- ", "* ",
    /// "• " become a "•" bullet, "N. " keeps its number, anything else has no bullet.
    /// Display only: Copy and Paste always use the raw stored text.
    static func displayLines(_ text: String) -> [DisplayLine] {
        text.components(separatedBy: "\n").map { line in
            for marker in ["- ", "* ", "\u{2022} "] where line.hasPrefix(marker) {
                return DisplayLine(bullet: "\u{2022}", text: String(line.dropFirst(marker.count)))
            }
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
                return DisplayLine(bullet: digits + ".", text: String(line.dropFirst(digits.count + 2)))
            }
            return DisplayLine(bullet: nil, text: line)
        }
    }

    /// Design A9 "RTL": an entry reads right to left when its first strong
    /// character does (Hebrew, Arabic, Syriac, Thaana, N'Ko and their
    /// presentation forms), like CSS `dir="auto"`. Digits and punctuation are
    /// weak and skipped; no strong character at all means left to right.
    static func isRightToLeft(_ text: String) -> Bool {
        for s in text.unicodeScalars {
            switch s.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
                if s.properties.isAlphabetic { return true }
            default:
                if s.properties.isAlphabetic { return false }
            }
        }
        return false
    }

    /// Same shape as xhisper.sh's `jq -c` line: {"time":...,"text":...}, plus
    /// ,"app":... when the app is known.
    static func encode(_ e: HistoryEntry) -> String {
        func quoted(_ s: String) -> String {
            let data = try! JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])
            return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
        }
        let app = e.app.isEmpty ? "" : ",\"app\":\(quoted(e.app))"
        return "{\"time\":\(quoted(e.time)),\"text\":\(quoted(e.text))\(app)}"
    }

    /// Replace one entry's text in place (matched on time, old text and app; the app is kept):
    /// temp file created 0600, then renamed over the history.
    @discardableResult
    static func update(_ path: String, entry: HistoryEntry, newText: String) -> Bool {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        var lines = s.components(separatedBy: "\n")
        guard let i = lines.indices.reversed().first(where: { parse(Substring(lines[$0])) == entry }) else { return false }
        lines[i] = encode(entry.with(text: newText))
        let tmp = path + ".tmp"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        fchmod(fd, 0o600)
        let bytes = Array(lines.joined(separator: "\n").utf8)
        let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard written == bytes.count, rename(tmp, path) == 0 else { unlink(tmp); return false }
        return true
    }
}
