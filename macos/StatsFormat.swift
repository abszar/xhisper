import CoreGraphics
import Foundation

// The Stats tab's words and the waveform's geometry (spec "Stats tab"):
// everything the AppKit view shows that can be computed is decided here, so
// `make check` covers it. English only, numbers grouped with commas.

enum StatsFormat {
    static let dash = "\u{2013}"

    /// 12345 -> "12,345" (not the locale's separator: the window is English).
    static func number(_ n: Int) -> String {
        let digits = String(n.magnitude)
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + out
    }

    /// "42 s" under a minute, then "59 min", "1 h 23 min" (rounded to the
    /// second, then to the minute, so 59.6 s is "1 min").
    static func duration(seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0).rounded())
        if s < 60 { return "\(s) s" }
        let m = Int((Double(s) / 60).rounded())
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }

    /// "12,345 words in the last 30 days"; All: "500 words in 26 weeks".
    static func headline(words: Int, range: StatsRange, weeks: Int) -> String {
        let span: String
        switch range {
        case .week: span = "the last 7 days"
        case .month: span = "the last 30 days"
        case .all: span = weeks == 1 ? "1 week" : "\(weeks) weeks"
        }
        return "\(number(words)) \(words == 1 ? "word" : "words") in \(span)"
    }

    /// Time said, and typing time at `typingWPM` (≤ 0 counts as 40).
    static func subline(seconds: Double, words: Int, typingWPM: Int) -> String {
        guard words > 0 else { return "Nothing pasted in this range." }
        let wpm = typingWPM > 0 ? typingWPM : 40
        let typing = Double(words) / Double(wpm) * 60
        return "Said in \(duration(seconds: seconds)). Typing them would have taken about \(duration(seconds: typing))."
    }

    /// Words ÷ minutes said; "–" with no time.
    static func wordsPerMinute(words: Int, seconds: Double) -> String {
        guard seconds > 0, seconds.isFinite else { return dash }
        return number(Int((Double(words) / (seconds / 60)).rounded()))
    }

    /// The median stop-to-paste: "1.4 s", "–" with none.
    static func stopToPaste(_ s: Double?) -> String {
        guard let s, s.isFinite else { return dash }
        return String(format: "%.1f s", s)
    }

    /// One name per language: a code ("en", written when `language` is set)
    /// and Whisper's full name ("english", from auto-detect) both read
    /// "English". "" (unknown) stays "".
    static func languageName(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return "" }
        if key.count <= 3, let name = Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: key),
           name.lowercased() != key {
            return name
        }
        return key.capitalized
    }

    /// The bar's tip title: "Sat 5 Dec", "Week to 11 Dec", "2 weeks to 11 Dec".
    static func bucketLabel(_ b: StatsBucket, calendar: Calendar = .current) -> String {
        if b.days <= 1 { return format("EEE d MMM", b.start, calendar) }
        let end = calendar.date(byAdding: .day, value: b.days - 1, to: b.start) ?? b.start
        let weeks = b.days / 7
        return (weeks <= 1 ? "Week" : "\(weeks) weeks") + " to " + format("d MMM", end, calendar)
    }

    /// The bar's tip detail: "1,204 words, 14 dictations", or "nothing dictated".
    static func tipDetail(_ b: StatsBucket) -> String {
        guard b.dictations > 0 else { return "nothing dictated" }
        return "\(number(b.words)) \(b.words == 1 ? "word" : "words"), "
            + "\(number(b.dictations)) \(b.dictations == 1 ? "dictation" : "dictations")"
    }

    /// Under the chart: the first bar's label and "Today"; All: the first
    /// bar's month and "This week".
    static func axis(_ buckets: [StatsBucket], range: StatsRange, calendar: Calendar = .current) -> (from: String, to: String) {
        guard let first = buckets.first else { return ("", range == .all ? "This week" : "Today") }
        if range == .all { return (format("MMMM", first.start, calendar), "This week") }
        return (bucketLabel(first, calendar: calendar), "Today")
    }

    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
}

/// The day waveform: centre-aligned bars, `height` tall.
enum StatsChart {
    static let height: CGFloat = 180
    static let minBar: CGFloat = 4
    static let maxWidth: CGFloat = 26
    static let minWidth: CGFloat = 2

    /// 6 up to 26 bars, 4 above.
    static func gap(count: Int) -> CGFloat { count <= 26 ? 6 : 4 }

    /// The width shared out after the gaps, at most 26, at least 2.
    static func barWidth(count: Int, width: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let w = (width - gap(count: count) * CGFloat(count - 1)) / CGFloat(count)
        return min(maxWidth, max(minWidth, w))
    }

    /// Words against the busiest bar; 4 at least (an empty day is a 4 pt dot).
    static func barHeight(words: Int, max: Int) -> CGFloat {
        guard words > 0, max > 0 else { return minBar }
        return Swift.max(minBar, height * CGFloat(Swift.min(words, max)) / CGFloat(max))
    }

    /// Today and the bar under the pointer full ink; others 0.46; an empty day 0.3.
    static func opacity(isLast: Bool, zero: Bool, hovered: Bool) -> CGFloat {
        if isLast || hovered { return 1 }
        return zero ? 0.3 : 0.46
    }

    /// The bar under `x` (a gap belongs to the bar on its left); nil outside
    /// the bars, which are centred in `width`.
    static func column(at x: CGFloat, count: Int, width: CGFloat) -> Int? {
        guard count > 0 else { return nil }
        let bar = barWidth(count: count, width: width), gap = gap(count: count)
        let total = bar * CGFloat(count) + gap * CGFloat(count - 1)
        let rel = x - (width - total) / 2
        guard rel >= 0, rel < total else { return nil }
        return min(count - 1, Int(rel / (bar + gap)))
    }
}
