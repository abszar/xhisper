import CoreGraphics
import Foundation

// Pure geometry and timing for the history window (design A8 / A9), kept out
// of AppKit so `make check` can selftest it.

/// A CSS cubic-bezier timing curve: maps elapsed fraction to progress.
struct Curve {
    let x1: Double, y1: Double, x2: Double, y2: Double

    static let out = Curve(x1: 0.16, y1: 1, x2: 0.3, y2: 1)
    static let `in` = Curve(x1: 0.4, y1: 0, x2: 1, y2: 1)
    static let std = Curve(x1: 0.2, y1: 0, x2: 0, y2: 1)
    static let linear = Curve(x1: 0, y1: 0, x2: 1, y2: 1)

    private func bezier(_ u: Double, _ a: Double, _ b: Double) -> Double {
        // B(u) with P0 = 0, P3 = 1.
        let v = 1 - u
        return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
    }

    /// Progress at time fraction t (clamped to 0...1).
    func callAsFunction(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        // Solve x(u) = t; x is monotonic since x1, x2 are in 0...1.
        var u = t
        for _ in 0..<8 {
            let x = bezier(u, x1, x2) - t
            if abs(x) < 1e-6 { return bezier(u, y1, y2) }
            let v = 1 - u
            let dx = 3 * v * v * x1 + 6 * v * u * (x2 - x1) + 3 * u * u * (1 - x2)
            if abs(dx) < 1e-6 { break }
            u -= x / dx
        }
        // Newton stalled (flat start of the curve): bisect.
        var lo = 0.0, hi = 1.0
        u = t
        for _ in 0..<40 {
            let x = bezier(u, x1, x2)
            if abs(x - t) < 1e-7 { break }
            if x < t { lo = u } else { hi = u }
            u = (lo + hi) / 2
        }
        return bezier(u, y1, y2)
    }
}

enum HistoryLayout {
    static let defaultSize = CGSize(width: 720, height: 500)
    static let minSize = CGSize(width: 600, height: 360)

    /// The size to open at from the saved one: none, or one narrower or lower
    /// than the minimum (the one-pane window's 440 x 520), opens at the default.
    static func restoredSize(_ saved: CGSize?) -> CGSize {
        guard let s = saved, s.width >= minSize.width, s.height >= minSize.height else { return defaultSize }
        return s
    }
    /// Bottom edge above the Dock, the same as the pill's.
    static let bottomGap: CGFloat = 55
    static let screenMargin: CGFloat = 12
    /// Max height = visible height minus this.
    static let heightReserve: CGFloat = 120
    static let grab: CGFloat = 6

    static func maxSize(visible: CGRect) -> CGSize {
        CGSize(width: visible.width - 2 * screenMargin, height: visible.height - heightReserve)
    }

    /// Clamp to min and max; the minimum wins on a screen too small for it.
    static func clamp(_ size: CGSize, visible: CGRect) -> CGSize {
        let top = maxSize(visible: visible)
        return CGSize(width: max(minSize.width, min(top.width, size.width)).rounded(),
                      height: max(minSize.height, min(top.height, size.height)).rounded())
    }

    /// Where the window opens: centred on the screen, bottom edge where the
    /// pill's is, kept 12 pt inside the visible frame. Screen coordinates (y up).
    static func frame(size: CGSize, visible: CGRect) -> CGRect {
        let s = clamp(size, visible: visible)
        var x = (visible.midX - s.width / 2).rounded()
        var y = visible.minY + bottomGap
        x = max(visible.minX + screenMargin, min(visible.maxX - screenMargin - s.width, x))
        y = max(visible.minY + screenMargin, min(visible.maxY - screenMargin - s.height, y))
        return CGRect(x: x, y: y, width: s.width, height: s.height)
    }

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let bottom = Edges(rawValue: 4)
        static let top = Edges(rawValue: 8)
    }

    /// How far a corner's zone runs along each edge: the window radius, so the
    /// corner is grabbable on the card and not only on its clear rounded-off tip.
    static let cornerSpan: CGFloat = 19

    /// The edges whose grab zone holds p (window coordinates, y up). Edge bands
    /// are `grab` deep; corners are L-shaped, `grab` deep and `cornerSpan` long.
    static func edges(at p: CGPoint, in size: CGSize) -> Edges {
        guard p.x >= 0, p.y >= 0, p.x <= size.width, p.y <= size.height else { return [] }
        let nearLeft = p.x < grab, nearRight = p.x > size.width - grab
        let nearBottom = p.y < grab, nearTop = p.y > size.height - grab
        var e: Edges = []
        if nearLeft || nearRight {
            e.insert(nearLeft ? .left : .right)
            if p.y < cornerSpan { e.insert(.bottom) } else if p.y > size.height - cornerSpan { e.insert(.top) }
        }
        if nearBottom || nearTop {
            e.insert(nearBottom ? .bottom : .top)
            if p.x < cornerSpan { e.insert(.left) } else if p.x > size.width - cornerSpan { e.insert(.right) }
        }
        return e
    }

    // MARK: Selection, edit, toasts, live arrival (A3, A4, A7)

    /// ↑ / ↓: the Enter target moves by `delta` rows and stops at either end.
    static func moveTarget(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, min(count - 1, index + delta))
    }

    /// What a change of the history file does to the shown list.
    enum Arrival: Equatable {
        /// Nothing to do.
        case same
        /// `count` new entries go on top; the old rows after the first `keep`
        /// are dropped (the file was trimmed to history-size).
        case insert(count: Int, keep: Int)
        /// Anything else (an edit made elsewhere, a cleared file): rebuild.
        case rebuild
    }

    /// Diff the file (newest first) against the shown entries, matched on time
    /// and text: the normal case is new dictations prepended, with the oldest
    /// trimmed off the end. At least one shown entry must still be there, so a
    /// replaced file rebuilds; an empty list rebuilds too (it shows the empty state).
    static func arrival(shown: [HistoryEntry], file: [HistoryEntry]) -> Arrival {
        if shown == file { return .same }
        guard !shown.isEmpty, !file.isEmpty else { return .rebuild }
        for k in 0..<file.count {
            let keep = file.count - k
            guard keep <= shown.count else { continue }
            // The new entries must really be new (not shown rows moved up).
            if file[k...].elementsEqual(shown[..<keep]), !file[..<k].contains(where: shown.contains) {
                return .insert(count: k, keep: keep)
            }
        }
        return .rebuild
    }

    /// The Enter target after `inserted` rows land on top (keeping `keep` old
    /// rows): it stays on its entry when the user had moved it off the newest
    /// and the entry is still shown, else it goes to the (new) newest.
    /// `pinned`: an edit just closed on the target (the arrival was held
    /// during it), so it stays on that entry even on the newest (spec,
    /// "Arrival during an edit").
    static func targetAfterArrival(_ target: Int, inserted: Int, keep: Int, pinned: Bool = false) -> Int {
        (target > 0 || pinned) && target < keep ? target + inserted : 0
    }

    /// The "N new" chip's label.
    static func newChipLabel(_ count: Int) -> String { "\(count) new" }

    /// How an arrival shows (spec, "How today's behaviours map"): at the top
    /// of a visible list the rows slide in; scrolled down they land without
    /// motion and the "N new" chip counts them; behind the other tab, neither.
    static func arrivalMotion(tabVisible: Bool, scrolled: Bool) -> (animated: Bool, chip: Bool) {
        guard tabVisible else { return (false, false) }
        return (!scrolled, scrolled)
    }

    // MARK: Two panes (spec 2026-12-11, "History tab")

    /// One line of the left list: a day label or an entry (its index in the entries).
    enum ListItem: Equatable { case day(String), entry(Int) }

    /// Entries (newest first) with a day label wherever the day differs from
    /// the row above. A row whose stamp cannot be read joins the group above
    /// (the first row then has no label); a future stamp counts as today.
    static func listItems(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current) -> [ListItem] {
        var items: [ListItem] = []
        var current: String?
        for (i, entry) in entries.enumerated() {
            let label = HistoryStore.dayLabel(entry.time, now: now, calendar: calendar)
            if !label.isEmpty, label != current {
                items.append(.day(label))
                current = label
            }
            items.append(.entry(i))
        }
        return items
    }

    /// The positions in `items` still shown after an arrival that keeps the
    /// first `keep` entries: entries past it go, and so does a day label left
    /// with no entry under it.
    static func keptPositions(_ items: [ListItem], keep: Int) -> [Int] {
        var out: [Int] = []
        var label: Int?
        for (n, item) in items.enumerated() {
            switch item {
            case .day: label = n
            case let .entry(i):
                guard i < keep else { continue }
                if let l = label { out.append(l); label = nil }
                out.append(n)
            }
        }
        return out
    }

    /// The labels and rows an arrival adds on top of the list, and where.
    struct Splice: Equatable { let insert: [ListItem]; let at: Int }

    /// Inserting `insert` at position `at` of `kept` (the items still shown,
    /// their entries already shifted by `count`) gives `next`. `at` is 1 when
    /// the new rows join the group of the first label already shown. nil when
    /// they do not line up (the day changed meanwhile): rebuild instead.
    static func arrivalSplice(kept: [ListItem], next: [ListItem], count: Int) -> Splice? {
        var p = 0
        if count > 0 {
            guard let last = next.firstIndex(of: .entry(count - 1)) else { return nil }
            p = last + 1
        }
        let rest = Array(next[p...])
        if rest == kept { return Splice(insert: Array(next[..<p]), at: 0) }
        if case .day = kept.first, p > 0, next.first == kept.first, rest == Array(kept.dropFirst()) {
            return Splice(insert: Array(next[1..<p]), at: 1)
        }
        return nil
    }

    /// The selected index after the list is rebuilt from `file` (newest first).
    /// On the newest it goes to the new newest; moved to an older entry it
    /// stays on that entry; an entry no longer in the file falls back to the
    /// newest. `pinned`: an edit just closed on `selected` (the window's
    /// finishEdit passes true): the entry, which carries its saved text and
    /// app, keeps the selection wherever it now is, the newest included
    /// (spec, "Arrival during an edit": the selection stays on the edited entry).
    static func selectionAfterRebuild(selected: HistoryEntry?, wasIndex: Int, file: [HistoryEntry], pinned: Bool = false) -> Int {
        guard let s = selected, !file.isEmpty, wasIndex > 0 || pinned else { return 0 }
        return file.firstIndex(of: s) ?? 0
    }

    /// The footer's right text: "N of {history-size} kept", "N kept" past the
    /// size, "History is off" at history-size 0.
    static func keptLabel(count: Int, size: Int) -> String {
        if size <= 0 { return "History is off" }
        return count > size ? "\(count) kept" : "\(count) of \(size) kept"
    }

    /// The empty state's line, with the real history-size.
    static func emptyBody(size: Int) -> String {
        if size <= 0 { return "History is off (history-size : 0 in xhisperrc)." }
        let kept = size == 1 ? "Your last dictation" : "Your last \(size) dictations"
        return "Hold your dictation hotkey and speak. \(kept) will show up here."
    }

    /// The footer's key hints, per tab (spec "Footer"). An edit only exists
    /// on the History tab.
    static func footerHints(tab: WindowTab, editing: Bool, empty: Bool, pasteTarget: Bool) -> [(key: String, label: String)] {
        if tab == .stats { return [("⇥", "History"), ("esc", "Close")] }
        if editing { return [("↩", "Save"), ("⇧↩", "New line"), ("esc", "Cancel")] }
        if empty { return [("⇥", "Stats"), ("esc", "Close")] }
        return [("↑↓", "Move"), ("↩", pasteTarget ? "Paste" : "Copy"), ("⇥", "Stats"), ("esc", "Close")]
    }

    /// The footer's right text: what History keeps, or on Stats the promise
    /// that only counts are recorded.
    static func footerText(tab: WindowTab, count: Int, size: Int) -> String {
        tab == .stats ? "Counts only, never your text" : keptLabel(count: count, size: size)
    }

    /// Whether the right pane rebuilds its action buttons: the first time, for
    /// another paste app, or when another entry shows while a Copied morph
    /// runs (the check belongs to the entry that was copied). The same entry
    /// (a time refresh, an arrival that keeps the selection) keeps its morph.
    static func rebuildActions(empty: Bool, pasteChanged: Bool, entryChanged: Bool, copiedShowing: Bool) -> Bool {
        empty || pasteChanged || (entryChanged && copiedShowing)
    }

    /// Text commands the editor swallows: no tab character goes into a
    /// dictation, from Tab, ⇧Tab or ⌥Tab (spec: Tab types nothing in the editor).
    static let editorIgnoredCommands: Set<String> = ["insertTab:", "insertBacktab:", "insertTabIgnoringFieldEditor:"]

    /// `history --snapshot FILE [--now STAMP]`, a headless check.
    enum SnapshotRequest: Equatable { case usage, run(file: String, now: Date?) }

    /// nil when no snapshot is asked for. `.usage` when FILE is missing, the
    /// stamp is missing or unreadable, or XHISPER_HISTORY_FILE is unset: the
    /// snapshot must never draw the user's real dictations into a PNG. With
    /// `--stats`, XHISPER_STATS_FILE must be set too, for the same reason.
    static func snapshotRequest(_ args: [String], env: [String: String]) -> SnapshotRequest? {
        guard let at = args.firstIndex(of: "--snapshot") else { return nil }
        func value(after i: Int) -> String? {
            i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : nil
        }
        func set(_ key: String) -> Bool { !(env[key] ?? "").isEmpty }
        guard let file = value(after: at), set("XHISPER_HISTORY_FILE") else { return .usage }
        if TabLogic.initial(args: args) == .stats && !set("XHISPER_STATS_FILE") { return .usage }
        if let r = args.firstIndex(of: "--range"), value(after: r).flatMap(StatsRange.init(rawValue:)) == nil { return .usage }
        guard let n = args.firstIndex(of: "--now") else { return .run(file: file, now: nil) }
        guard let stamp = value(after: n), let date = HistoryStore.date(stamp) else { return .usage }
        return .run(file: file, now: date)
    }

    /// Toast holds in seconds (A9 §7): Saved 1.8, Learned 3.5 (paused while
    /// hovered), Could not save 6 (or until the next action), Unlearned 1.8.
    enum Toast { case saved, learned, failed, unlearned }
    static func toastHold(_ t: Toast) -> Double {
        switch t {
        case .saved, .unlearned: return 1.8
        case .learned: return 3.5
        case .failed: return 6
        }
    }

    /// Every whole-word occurrence of `words` in `text`, as UTF-16 ranges (for
    /// the learned-word highlight). Whole word: no letter or digit on either side.
    static func wordRanges(_ words: [String], in text: String) -> [NSRange] {
        let s = text as NSString
        func isWordUnit(_ i: Int) -> Bool {
            guard i >= 0, i < s.length else { return false }
            let u = s.character(at: i)
            if UTF16.isLeadSurrogate(u) || UTF16.isTrailSurrogate(u) { return true }
            return Unicode.Scalar(u).map { CharacterSet.alphanumerics.contains($0) } ?? false
        }
        var out: [NSRange] = []
        for w in Set(words) where !w.isEmpty {
            var from = 0
            while from < s.length {
                let r = s.range(of: w, options: [.literal], range: NSRange(location: from, length: s.length - from))
                guard r.location != NSNotFound else { break }
                if !isWordUnit(r.location - 1) && !isWordUnit(NSMaxRange(r)) { out.append(r) }
                from = r.location + max(1, r.length)
            }
        }
        return out.sorted { $0.location < $1.location }
    }

    /// The frame after dragging `edges` by (dx, dy) from `start`. The opposite
    /// edges stay put, also when the size hits its min or max.
    static func resize(_ start: CGRect, edges: Edges, dx: CGFloat, dy: CGFloat, visible: CGRect) -> CGRect {
        let top = maxSize(visible: visible)
        func fit(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(hi, v)).rounded() }
        var r = start
        if edges.contains(.right) {
            r.size.width = fit(start.width + dx, minSize.width, top.width)
        } else if edges.contains(.left) {
            r.size.width = fit(start.width - dx, minSize.width, top.width)
            r.origin.x = start.maxX - r.width
        }
        if edges.contains(.top) {
            r.size.height = fit(start.height + dy, minSize.height, top.height)
        } else if edges.contains(.bottom) {
            r.size.height = fit(start.height - dy, minSize.height, top.height)
            r.origin.y = start.maxY - r.height
        }
        return r
    }
}

/// The window's two tabs (spec "Window"): History | Stats.
enum WindowTab: String { case history, stats }

/// Which tab shows: on open, on Tab, on a raise. Never switched under an
/// open edit (the editor's text would vanish behind the other tab).
enum TabLogic {
    /// `Xhisper history --stats` (and its snapshot) open on Stats; anything else on History.
    static func initial(args: [String]) -> WindowTab {
        args.contains("--stats") ? .stats : .history
    }

    /// A snapshot's Stats range: `--range 7|30|all`, else 30 days (the range on open).
    static func range(args: [String]) -> StatsRange {
        guard let i = args.firstIndex(of: "--range"), i + 1 < args.count,
              let r = StatsRange(rawValue: args[i + 1]) else { return .month }
        return r
    }

    /// Tab and ⇧Tab flip between the two, not while editing.
    static func afterTabKey(_ tab: WindowTab, editing: Bool) -> WindowTab {
        if editing { return tab }
        return tab == .history ? .stats : .history
    }

    /// A second launch asks for a tab (SIGUSR1 History, SIGUSR2 Stats): the
    /// window switches to it, unless an edit is open.
    static func afterRaise(_ tab: WindowTab, asked: WindowTab, editing: Bool) -> WindowTab {
        editing ? tab : asked
    }
}

/// The two panes' numbers (spec 2026-12-11, "History tab"), in points.
enum PaneLayout {
    /// Left list: 274 wide, 8 padding; rows 34 high, radius 9, columns
    /// icon 18 / text / time with 9 between.
    static let listWidth: CGFloat = 274, listPadding: CGFloat = 8, rowHeight: CGFloat = 34, rowRadius: CGFloat = 9
    static let rowIcon: CGFloat = 18, rowGap: CGFloat = 9
    /// Right pane: padding 16 20 14, text 14 on a 22.4 line, capsules 26 high.
    static let detailPadding = (top: CGFloat(16), side: CGFloat(20), bottom: CGFloat(14))
    static let detailFont: CGFloat = 14, detailLineHeight: CGFloat = 22.4, actionHeight: CGFloat = 26

    /// A list row's background (white alpha): selected 0.09, hovered 0.04.
    static func rowFill(selected: Bool, hovered: Bool) -> CGFloat {
        selected ? 0.09 : hovered ? 0.04 : 0
    }
}

/// A dictation running (xhisper.sh, between its hotkey and its paste): the
/// History window must not hold the keys then, or ⌘V lands in the panel.
enum Pipeline {
    /// Past this a pipeline is wedged, not busy (xhisper.sh's own bound is
    /// max-recording-seconds + both timeouts + 60, 480 s by default).
    static let maxAge: Double = 1800

    /// xhisper.pid is "PID EPOCH".
    static func parse(_ s: String) -> (pid: pid_t, epoch: Double?)? {
        let parts = s.split(whereSeparator: { $0 == " " || $0 == "\n" })
        guard let first = parts.first, let pid = pid_t(first), pid > 0 else { return nil }
        return (pid, parts.dropFirst().first.flatMap { Double($0) })
    }

    /// Same test as xhisper.sh's instance_alive: alive, running something
    /// named xhisper (a reused pid is not), and not wedged.
    static func isLive(alive: Bool, argv: [String], epoch: Double?, now: Double) -> Bool {
        guard alive, argv.contains(where: { $0.contains("xhisper") }) else { return false }
        guard let e = epoch else { return true }
        return now - e < maxAge
    }

    /// The live pipeline's pid, nil when none.
    static func current(_ file: String = Runtime.path("xhisper.pid")) -> pid_t? {
        guard let s = try? String(contentsOfFile: file, encoding: .utf8), let p = parse(s) else { return nil }
        return isLive(alive: isAlive(p.pid), argv: processArgs(p.pid), epoch: p.epoch,
                      now: Date().timeIntervalSince1970) ? p.pid : nil
    }

    enum Change: Equatable { case none, started, finished }

    /// Between two looks: another pid is a new dictation (also when one ended
    /// and the next began in between), no pid after one is the paste done.
    static func change(was: pid_t?, now: pid_t?) -> Change {
        if let n = now, n != was { return .started }
        if now == nil, was != nil { return .finished }
        return .none
    }
}
