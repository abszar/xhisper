import Foundation

// The Stats tab's numbers for one range (spec "Stats tab"): day bars (week
// bars for All), totals over delivered (pasted or copied) lines, and what
// xhisper did. Days are local calendar days (`startOfDay`, day components),
// never 86400 s steps, so a 23 or 25 hour day is still one bar.

enum StatsRange: String, CaseIterable {
    case week = "7", month = "30", all

    var title: String {
        switch self {
        case .week: return "7 days"
        case .month: return "30 days"
        case .all: return "All"
        }
    }
}

struct StatsBucket: Equatable {
    let start: Date
    let days: Int
    var words = 0
    var dictations = 0
    var seconds = 0.0
}

/// One row of "Where you dictate" or "Languages"; key "" is Other.
struct StatsShare: Equatable {
    let key: String
    let percent: Int
}

struct StatsSummary: Equatable {
    let range: StatsRange
    let buckets: [StatsBucket]                 // oldest first; the last one holds today
    let words: Int, dictations: Int, seconds: Double      // delivered (pasted or copied) lines only
    let stopToPaste: Double?                   // median
    let trimmed: Int, learned: Int, silent: Int, failed: Int
    let isEmpty: Bool                          // no line at all in the range
    let apps: [StatsShare]                     // by words, bundle ids, top 4 + Other
    let languages: [StatsShare]                // by words, StatsFormat.languageName, top 3 + Other
    private let coveredWeeks: Int

    /// All: the weeks covered from the first line's day to today; else 0.
    var weeks: Int { range == .all ? coveredWeeks : 0 }

    static func make(_ lines: [StatsLine], range: StatsRange, now: Date, calendar: Calendar = .current) -> StatsSummary {
        let today = calendar.startOfDay(for: now)
        /// Whole days from the line's day back to today; a future line is today (0).
        func daysBack(_ date: Date) -> Int {
            max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0)
        }

        // Bar layout: `count` bars of `days` days, the last one ending today.
        var count: Int, days: Int, weeks = 0
        switch range {
        case .week: (count, days) = (7, 1)
        case .month: (count, days) = (30, 1)
        case .all:
            let span = (lines.map { daysBack($0.date) }.max() ?? 0) + 1
            weeks = max(1, (span + 6) / 7)
            let perBar = max(1, (weeks + 51) / 52)
            (count, days) = ((weeks + perBar - 1) / perBar, 7 * perBar)
        }
        var buckets = (0..<count).map { i -> StatsBucket in
            let back = (count - i) * days - 1
            return StatsBucket(start: calendar.date(byAdding: .day, value: -back, to: today) ?? today, days: days)
        }

        var words = 0, dictations = 0, seconds = 0.0, trimmed = 0, learned = 0, silent = 0, failed = 0
        var stops: [Double] = []
        var appWords: [String: Int] = [:], languageWords: [String: Int] = [:]
        var any = false
        for line in lines {
            let index = count - 1 - daysBack(line.date) / days
            guard index >= 0 else { continue }
            any = true
            switch (line.event, line.outcome) {
            case ("dictation", let o?) where o.delivered:
                words += line.words; dictations += 1; seconds += line.seconds
                trimmed += max(0, line.rawWords - line.words)
                if let s = line.stopToPaste { stops.append(s) }
                buckets[index].words += line.words
                buckets[index].dictations += 1
                buckets[index].seconds += line.seconds
                appWords[line.app, default: 0] += line.words
                // An unknown language is not another language: left out (M17).
                let language = StatsFormat.languageName(line.language)
                if !language.isEmpty { languageWords[language, default: 0] += line.words }
            case ("dictation", .silent?): silent += 1
            case ("dictation", .failed?): failed += 1
            case ("learned", _): learned += line.count
            case ("unlearned", _): learned -= line.count
            default: break
            }
        }
        return StatsSummary(range: range, buckets: buckets, words: words, dictations: dictations, seconds: seconds,
                            stopToPaste: median(stops), trimmed: trimmed, learned: max(0, learned),
                            silent: silent, failed: failed, isEmpty: !any,
                            apps: shares(appWords, top: 4), languages: shares(languageWords, top: 3),
                            coveredWeeks: weeks)
    }

    /// The `top` heaviest named keys (ties by key), then one Other row ("")
    /// for the rest plus the "" weight, left out at 0. Percentages by largest
    /// remainder, so they sum to 100 (a tie goes to the row listed first).
    /// [] when the total is 0 or no named key has weight.
    static func shares(_ weights: [String: Int], top: Int) -> [StatsShare] {
        let named = weights.filter { !$0.key.isEmpty && $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        guard !named.isEmpty else { return [] }
        var rows = named.prefix(max(0, top)).map { (key: $0.key, weight: $0.value) }
        let other = named.dropFirst(max(0, top)).reduce(0) { $0 + $1.value } + max(0, weights[""] ?? 0)
        if other > 0 { rows.append((key: "", weight: other)) }
        let total = rows.reduce(0) { $0 + $1.weight }
        var percents = rows.map { $0.weight * 100 / total }
        let byRemainder = rows.indices.sorted {
            let a = rows[$0].weight * 100 % total, b = rows[$1].weight * 100 % total
            return a != b ? a > b : $0 < $1
        }
        for i in byRemainder.prefix(100 - percents.reduce(0, +)) { percents[i] += 1 }
        return rows.indices.map { StatsShare(key: rows[$0].key, percent: percents[$0]) }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted(), mid = v.count / 2
        return v.count % 2 == 1 ? v[mid] : (v[mid - 1] + v[mid]) / 2
    }
}
