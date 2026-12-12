import Foundation

// xhisperrc, read the way xhisper.sh reads it: `key : value` lines, a line
// starting with # skipped, the key and value trimmed, a quoted value taken
// verbatim up to its closing quote, an unquoted one cut at " # comment".
// The last line for a key wins; a line without a colon has an empty value.

enum Config {
    /// $XDG_CONFIG_HOME/xhisper/xhisperrc, else ~/.config/xhisper/xhisperrc
    /// (an empty XDG_CONFIG_HOME counts as unset, like `${VAR:-…}`).
    static func path(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.config")
        return base + "/xhisper/xhisperrc"
    }

    /// The file's text, "" when it cannot be read.
    static func load(_ path: String = Config.path()) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    /// The last value set for `key`, nil when the key is absent.
    static func value(_ key: String, in text: String) -> String? {
        var found: String?
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") { continue }
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let k = parts[0].trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty, k == key else { continue }
            found = clean(parts.count > 1 ? String(parts[1]) : "")
        }
        return found
    }

    /// xhisper.sh's clean_config_value.
    static func clean(_ raw: String) -> String {
        let v = raw.drop { $0 == " " || $0 == "\t" }
        if v.hasPrefix("\"") {
            let inner = v.dropFirst()
            return String(inner.prefix { $0 != "\"" })
        }
        var cut = Substring(v)
        var prev: Character?
        for i in v.indices {
            if v[i] == "#", let p = prev, p == " " || p == "\t" {
                cut = v[..<i]
                break
            }
            prev = v[i]
        }
        return cut.trimmingCharacters(in: .whitespaces)
    }

    /// Absent, empty or not an integer: `d`.
    static func int(_ key: String, default d: Int, in text: String) -> Int {
        value(key, in: text).flatMap { Int($0) } ?? d
    }

    /// Only "true" and "false" count; anything else is `d`.
    static func bool(_ key: String, default d: Bool, in text: String) -> Bool {
        switch value(key, in: text) {
        case "true": return true
        case "false": return false
        default: return d
        }
    }

    /// A switch that is on by default (`stats`): on when absent, empty or
    /// "true", off for any other value. Same rule as xhisper.sh
    /// (`stats="${value:-true}"`, then `= "true"`) and xhisper-learn.
    static func enabled(_ key: String, in text: String) -> Bool {
        let v = value(key, in: text) ?? ""
        return v.isEmpty || v == "true"
    }

    /// typing-wpm (the Stats sub line's typing speed): a positive whole
    /// number, else 40.
    static func typingWPM(in text: String) -> Int {
        guard let n = value("typing-wpm", in: text).flatMap({ Int($0) }), n > 0 else { return 40 }
        return n
    }

    /// history-size as xhisper.sh uses it: 20 when the key is absent, else its
    /// number; anything that is not a number counts as 0, which turns history
    /// off (`[ "$history_size" -gt 0 ]` fails there too).
    static func historySize(in text: String) -> Int {
        guard let v = value("history-size", in: text) else { return 20 }
        return Int(v) ?? 0
    }
}
