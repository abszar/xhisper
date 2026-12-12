import Foundation

// stats.jsonl, written by xhisper.sh (dictation lines) and xhisper-learn
// (learned / unlearned lines): counts and timings, never any text. Read here
// for the History window's Stats tab. This file never opens history.jsonl.
// A half-written or foreign line is skipped; a field of the wrong type reads
// as 0 or "", never a crash.

enum StatsOutcome: String {
    case pasted, copied, silent, cancelled, failed

    /// The dictation reached the user: pasted, or left in the clipboard
    /// (`copied`, no text field focused). Counts in words, time and shares.
    var delivered: Bool { self == .pasted || self == .copied }
}

struct StatsLine: Equatable {
    let date: Date
    let event: String            // "dictation", "learned", "unlearned"
    let outcome: StatsOutcome?   // dictation only
    let seconds: Double, words: Int, rawWords: Int
    let app: String, language: String
    let stopToPaste: Double?
    let count: Int               // learned / unlearned
}

enum StatsStore {
    static let events: Set<String> = ["dictation", "learned", "unlearned"]

    /// $XHISPER_STATS_FILE, else ${XDG_STATE_HOME:-~/.local/state}/xhisper/stats.jsonl
    /// (empty variables count as unset, like the shell's `${VAR:-…}`).
    static func defaultPath(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = env["XHISPER_STATS_FILE"], !p.isEmpty { return p }
        let state = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.local/state")
        return state + "/xhisper/stats.jsonl"
    }

    /// nil: not a JSON object, no readable time, unknown event, or a dictation
    /// with no known outcome. Only the keys below are read (no `text` exists).
    /// `dates`: the stamp parser, HistoryStore's shared (main thread) one by default.
    static func parse(_ line: Substring, dates: DateFormatter? = nil) -> StatsLine? {
        guard !line.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let stamp = obj["time"] as? String,
              let date = dates.map({ $0.date(from: stamp) }) ?? HistoryStore.date(stamp),
              let event = obj["event"] as? String, events.contains(event) else { return nil }
        var outcome: StatsOutcome?
        if event == "dictation" {
            guard let raw = obj["outcome"] as? String, let o = StatsOutcome(rawValue: raw) else { return nil }
            outcome = o
        }
        return StatsLine(date: date, event: event, outcome: outcome,
                         seconds: number(obj["seconds"]) ?? 0,
                         words: integer(obj["words"]), rawWords: integer(obj["raw_words"]),
                         app: obj["app"] as? String ?? "",
                         language: (obj["language"] as? String ?? "").lowercased(),
                         stopToPaste: number(obj["stop_to_paste"]),
                         count: integer(obj["count"]))
    }

    /// File order; nothing when the file cannot be read. Safe on any thread
    /// (its own date parser): the window loads off the main thread.
    static func load(_ path: String) -> [StatsLine] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let dates = HistoryStore.makeParser()
        return s.split(separator: "\n").compactMap { parse($0, dates: dates) }
    }

    /// A finite JSON number ≥ 0; nil for null, a boolean, a string, a negative.
    private static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        return d.isFinite && d >= 0 ? d : nil
    }

    /// A whole number ≥ 0 that fits an Int, else 0.
    private static func integer(_ v: Any?) -> Int {
        number(v).flatMap { Int(exactly: $0) } ?? 0
    }
}
