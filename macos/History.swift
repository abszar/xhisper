import AppKit

// Port of xhisper-history: the last dictations in two panes, a list on the
// left (newest first, grouped by day) and the selected one in full on the
// right, with Copy and Edit, plus Paste when a text field had the focus as the
// window opened. Edit fixes an entry and learns the corrected words through
// `xhisper-learn diff` (JSON on stdin, never argv). One window at a time: a
// second launch raises the open one.
//
// The window is a borderless, non-activating panel (design A9): it takes the
// keys without activating Xhisper, so the app the user was typing in stays
// frontmost and Paste lands there. It closes on esc, ×, or a click elsewhere.

private let pidFile = Runtime.path("xhisper-history.pid")
private let sizeKey = "HistoryWindowSize"

final class HistoryController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    let path = HistoryStore.defaultPath()
    var window: HistoryWindow!
    let card = NSVisualEffectView()
    let header = HeaderView()
    let footer = FooterView()
    /// The tab shown (spec "Window"): History, or Stats from `--stats` / SIGUSR2.
    var tab: WindowTab = .history
    var tabMotion: Tween?
    /// The History tab's view: both panes, their empty state, the "N new"
    /// chip and the toasts, which hide with it.
    let historyPane = NSView()
    let statsView = StatsView()
    /// The Stats range: 30 days on open.
    var statsRange: StatsRange = .month
    let statsPath = StatsStore.defaultPath()
    /// stats.jsonl as last loaded; nil until the Stats tab first shows.
    var statsLines: [StatsLine]?
    var statsStamp = ""
    var statsLoading = false
    var statsReloadPending = false
    /// The day the Stats numbers were drawn for: a new day redraws them.
    var statsDay: Date?
    /// Left pane, its 1 pt line, right pane; hidden together for the empty state.
    let list = HistoryListView()
    let divider = NSView()
    let detail = HistoryDetailView()
    let emptyView = EmptyStateView()
    var entries: [HistoryEntry] = []
    /// history-size from xhisperrc, read on every rebuild (footer, empty state).
    var historySize = 20
    /// The clock: `Date()`, fixed by `--snapshot --now`.
    var clock: () -> Date = Date.init
    /// xhisperrc's text: the user's file, empty for `--snapshot` (reproducible PNGs).
    var config: () -> String = { Config.load() }
    /// The entry being edited, its field and its position.
    var editing: (entry: HistoryEntry, field: EditField, index: Int)?
    /// The file changed while an editor was open (or an arrival was still
    /// sliding in): applied when it closes (settles).
    var stale = false
    /// A retry is queued for an arrival that waited on the list's motion, and
    /// whether it came from a closed edit (B2: the selection stays on it).
    var retryPending = false
    var retryPinned = false
    /// The "N new" chip (A7): dictations that landed while the list was
    /// scrolled down. Centred on the list pane, 8 under the header.
    let newChip = NewChip()
    var newChipTop: NSLayoutConstraint!
    var newCount = 0
    var newChipShown = false
    var chipMotion: Tween?
    var fileStamp = ""
    /// The selected entry, which ↩ acts on (A9 §8): the newest on every open
    /// and raise, moved by ↑/↓ and clicks.
    var targetIndex = 0
    /// ↩ copied and the window is about to close: further ↩ do nothing.
    var closingAfterCopy = false
    var copyClose: DispatchWorkItem?
    /// Paste is fading the window out: a raise must not bring it back.
    var pasting = false
    /// The app whose focused text field Paste types into; nil hides Paste.
    var pasteTarget: NSRunningApplication?
    /// The app the user was in when the window opened: closing gives it the keys back.
    var returnApp: NSRunningApplication?
    /// Activate Xhisper when showing the window. Off for the pill's launch
    /// (`open -g`), where the panel takes the keys and the user's app stays
    /// frontmost; on for `xhisper --history` and a Finder double-click.
    var activateOnOpen = true
    var motion: Tween?
    /// Losing the key closes the window, but only once it has had it: not
    /// while it is still opening.
    var everKey = false
    /// The dictation pipeline seen on the last look (xhisper.pid), nil when none.
    var pipeline: pid_t?
    /// Shown while a dictation was running: no key until it has pasted.
    var awaitingKey = false
    var closing = false
    // Toasts (A4): one at a time.
    var toast: ToastView?
    var toastKind: HistoryLayout.Toast?
    var toastBottom: NSLayoutConstraint?
    var toastHold: DispatchWorkItem?
    var toastDeadline = Date()
    var toastRemaining: Double = 0
    var toastMotion: Tween?
    /// A toast fading out (180 ms); dropped at once when another comes in.
    var leavingToast: (view: ToastView, motion: Tween)?

    /// The app the user was typing in: the pill hands its pid over (it never
    /// takes focus), else whatever is frontmost. Never ourselves.
    static func findPasteTarget(pid: pid_t?) -> NSRunningApplication? {
        guard let app = userApp(pid: pid), AXIsProcessTrusted(),
              AXCommand.hasFocusedTextField(app.processIdentifier) else { return nil }
        return app
    }

    /// The pill's handed-over pid, else the frontmost app; never ourselves.
    static func userApp(pid: pid_t?) -> NSRunningApplication? {
        let me = Bundle.main.bundleIdentifier
        let app = pid.flatMap { NSRunningApplication(processIdentifier: $0) } ?? NSWorkspace.shared.frontmostApplication
        guard let app = app, app.processIdentifier != getpid(), me == nil || app.bundleIdentifier != me else { return nil }
        return app
    }

    /// Paste steps go to xhisper.log (never the text): a paste that lands
    /// nowhere is otherwise invisible.
    func log(_ message: String) { appendLine(Runtime.path("xhisper.log"), "History: " + message) }

    /// Hand the keys back to the user's app (see `AXCommand.refocus`).
    func handBackKeys(to app: NSRunningApplication?) {
        guard let app = app, !app.isTerminated else { return }
        let ax = AXIsProcessTrusted() ? AXCommand.refocus(app.processIdentifier) : "no accessibility"
        app.activate(options: [.activateIgnoringOtherApps])
        log("keys back to \(app.bundleIdentifier ?? "?") (\(ax))")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        makeWindow()
        window.onEscape = { [unowned self] in
            if self.editing != nil { self.finishEdit(save: false) } else { self.closeAnimated() }
        }
        window.onClose = { [unowned self] in self.closeAnimated() }
        window.onKey = { [unowned self] in self.handleKey($0) }

        populate()
        fileStamp = stamp(path)
        // Opened while a dictation runs (History chip on its pill): its paste
        // must reach the user's app, so the panel waits for it to finish.
        pipeline = Pipeline.current()
        if pipeline != nil { holdKey() }
        let watch = Timer(timeInterval: 0.25, repeats: true) { [unowned self] _ in self.watchPipeline() }
        watch.tolerance = 0.05
        RunLoop.main.add(watch, forMode: .common)
        // Live refresh when a new dictation lands while the window is open;
        // Stats reload too once they have been shown.
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [unowned self] _ in
            let now = self.stamp(self.path)
            if now != self.fileStamp { self.fileStamp = now; self.refreshFromFile() }
            if self.statsLines != nil, self.stamp(self.statsPath) != self.statsStamp { self.loadStats() }
        }
        // Relative times ("2 min ago") age while the window is open; a day change regroups the list.
        let times = Timer(timeInterval: 30, repeats: true) { [unowned self] _ in
            let now = self.clock()
            self.list.refreshTimes(now: now)
            self.detail.refreshTime(now: now)
            if let day = self.statsDay, !Calendar.current.isDate(day, inSameDayAs: now) { self.renderStats() }
        }
        times.tolerance = 1
        RunLoop.main.add(times, forMode: .common)
        presentAnimated()
    }

    /// The panel and its card, at the default size. Not shown: the live window
    /// is ordered in by `presentAnimated`, the snapshot never is.
    func makeWindow() {
        window = HistoryWindow(contentRect: NSRect(origin: .zero, size: HistoryLayout.defaultSize),
                               styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        window.title = "History"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.animationBehavior = .none  // the open/close motion is ours
        window.isMovableByWindowBackground = false
        // A clear window lets clicks on fully transparent pixels fall through to
        // the window below; the rounded-off corners hold the resize zones.
        window.ignoresMouseEvents = false
        window.isReleasedWhenClosed = false
        window.minSize = HistoryLayout.minSize
        window.delegate = self

        let root = HistoryRootView(frame: NSRect(origin: .zero, size: HistoryLayout.defaultSize))
        root.wantsLayer = true
        root.visibleFrame = { [unowned self] in (self.window.screen ?? NSScreen.main)?.visibleFrame ?? .zero }
        root.onResized = { [unowned self] in self.saveSize() }
        window.contentView = root
        buildCard(in: root)
    }

    /// Material, tint and edge (A9 §1), then header; the History tab (list
    /// (274) | 1 pt line | detail, or the empty state across both) or the
    /// Stats tab; footer.
    func buildCard(in root: NSView) {
        card.material = .hudWindow
        card.blendingMode = .behindWindow
        card.state = .active
        card.appearance = NSAppearance(named: .darkAqua)
        card.wantsLayer = true
        card.layer?.cornerRadius = HistoryStyle.radius
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.maskImage = HistoryStyle.roundedMask(radius: HistoryStyle.radius)
        card.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(card)

        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = HistoryStyle.surface.cgColor
        tint.layer?.cornerRadius = HistoryStyle.radius
        tint.layer?.cornerCurve = .continuous
        tint.layer?.borderWidth = 1  // drawn inside the bounds
        tint.layer?.borderColor = HistoryStyle.edge.cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(tint)

        divider.wantsLayer = true
        divider.layer?.backgroundColor = HistoryStyle.separator.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        list.onSelect = { [unowned self] in self.select($0) }
        list.onScroll = { [unowned self] scrolled in if !scrolled { self.hideNewChip() } }  // the new rows are in view
        detail.onPaste = { [unowned self] in self.pasteEntry(self.targetIndex) }
        detail.onCopy = { [unowned self] in self.copyEntry(self.targetIndex) }
        detail.onEdit = { [unowned self] in self.editEntry(self.targetIndex) }
        detail.onSave = { [unowned self] in self.finishEdit(save: true) }
        detail.onCancel = { [unowned self] in self.finishEdit(save: false) }

        emptyView.isHidden = true
        header.close.action = { [unowned self] in self.closeAnimated() }
        header.tabs.onSelect = { [unowned self] in self.setTab($0 == 1 ? .stats : .history) }
        header.range.selected = StatsRange.allCases.firstIndex(of: statsRange) ?? 1
        header.range.onSelect = { [unowned self] in
            self.statsRange = StatsRange.allCases[$0]
            self.refreshStats()
        }

        newChip.isHidden = true
        newChip.action = { [unowned self] in self.hideNewChip(); self.list.scrollToTop() }
        historyPane.translatesAutoresizingMaskIntoConstraints = false
        historyPane.wantsLayer = true
        for v in [list, divider, detail, emptyView, newChip] as [NSView] { historyPane.addSubview(v) }
        for v in [historyPane, statsView, header, footer] as [NSView] { card.addSubview(v) }
        newChipTop = newChip.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8)
        NSLayoutConstraint.activate([
            newChip.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            newChipTop,
            historyPane.topAnchor.constraint(equalTo: header.bottomAnchor),
            historyPane.bottomAnchor.constraint(equalTo: footer.topAnchor),
            historyPane.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            historyPane.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            statsView.topAnchor.constraint(equalTo: header.bottomAnchor),
            statsView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            statsView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            statsView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            card.topAnchor.constraint(equalTo: root.topAnchor),
            card.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: card.topAnchor),
            tint.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            header.topAnchor.constraint(equalTo: card.topAnchor),
            header.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            list.topAnchor.constraint(equalTo: header.bottomAnchor),
            list.bottomAnchor.constraint(equalTo: footer.topAnchor),
            list.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            list.widthAnchor.constraint(equalToConstant: PaneLayout.listWidth),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            divider.leadingAnchor.constraint(equalTo: list.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            detail.topAnchor.constraint(equalTo: header.bottomAnchor),
            detail.bottomAnchor.constraint(equalTo: footer.topAnchor),
            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            emptyView.topAnchor.constraint(equalTo: header.bottomAnchor),
            emptyView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            emptyView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        applyTab(animated: false)
    }

    /// Footer: the hints for the tab and state; "N of {history-size} kept",
    /// or on Stats "Counts only, never your text".
    func updateFooter() {
        let hints = HistoryLayout.footerHints(tab: tab, editing: editing != nil, empty: entries.isEmpty,
                                              pasteTarget: pasteTarget != nil)
        footer.setHints(hints, trailingText: HistoryLayout.footerText(tab: tab, count: entries.count, size: historySize))
    }

    // MARK: Tabs (spec "Window")

    /// Show `new` (a segment click, Tab, a raise): crossfade the two views,
    /// the range control and the footer follow. Never under an open edit.
    /// Nothing here asks for the keys: a switch made while a dictation runs
    /// leaves them with the user's app.
    func setTab(_ new: WindowTab, animated: Bool = true) {
        guard new != tab, editing == nil else { return }
        tab = new
        // The hidden tab must not keep the focus (a selection in the right pane).
        window.makeFirstResponder(nil)
        applyTab(animated: animated)
    }

    /// Show the current tab: 150 ms crossfade (curve std), none with Reduce Motion.
    func applyTab(animated: Bool) {
        let shown: NSView = tab == .history ? historyPane : statsView
        let hidden: NSView = tab == .history ? statsView : historyPane
        header.tabs.selected = tab == .history ? 0 : 1
        header.range.isHidden = tab != .stats
        if tab == .stats { refreshStats() }
        updateFooter()
        tabMotion?.stop()
        tabMotion = nil
        let from = shown.isHidden ? 0 : shown.alphaValue
        shown.isHidden = false
        guard animated, !HistoryStyle.reduceMotion, !hidden.isHidden else {
            shown.alphaValue = 1
            hidden.isHidden = true
            hidden.alphaValue = 1
            return
        }
        let out = hidden.alphaValue
        tabMotion = Tween(duration: 0.15, curve: .std, step: { e in
            shown.alphaValue = from + (1 - from) * e
            hidden.alphaValue = out * (1 - e)
        }, done: { [weak self] in
            hidden.isHidden = true
            hidden.alphaValue = 1
            self?.tabMotion = nil
        })
    }

    /// The Stats tab for the chosen range: loaded on its first show, then
    /// redrawn from the loaded lines (a range change, a reload).
    func refreshStats() {
        // A range click before the first load lands draws with it, no second load.
        if statsLines == nil { if !statsLoading { loadStats() } } else { renderStats() }
    }

    /// Read stats.jsonl off the main thread, draw it on the main thread. One
    /// load at a time; a change meanwhile loads again once it lands.
    func loadStats() {
        guard !statsLoading else { statsReloadPending = true; return }
        statsLoading = true
        statsStamp = stamp(statsPath)
        let file = statsPath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let lines = StatsStore.load(file)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.statsLoading = false
                self.statsLines = lines
                self.renderStats()
                if self.statsReloadPending { self.statsReloadPending = false; self.loadStats() }
            }
        }
    }

    /// The loaded lines for `statsRange`, `typing-wpm` and `stats` from xhisperrc.
    func renderStats() {
        guard let lines = statsLines else { return }
        let rc = config(), now = clock()
        statsDay = now
        statsView.show(StatsSummary.make(lines, range: statsRange, now: now),
                       typingWPM: Config.typingWPM(in: rc), statsOn: Config.enabled("stats", in: rc))
    }

    // Not while pasting: hiding the panel before ⌘V counts as closing the
    // last window, and quitting there dropped every paste.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !pasting }

    func applicationWillTerminate(_ notification: Notification) {
        if readPid(pidFile) == getpid() { unlink(pidFile) }
    }

    /// Edit/Close shortcuts (Cmd+C/V/X/A/Z, Cmd+W) need a main menu, even for
    /// an app without a Dock icon.
    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    /// A file's modification time and size, to notice a change (1 s check).
    func stamp(_ file: String) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: file)
        return "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\((a?[.size] as? Int) ?? -1)"
    }

    /// The whole list from the file, the selection on the newest and in view:
    /// on open and on a raise.
    func populate() {
        rebuild(HistoryStore.load(path), keepPlace: false)
        list.select(targetIndex, reveal: true)
    }

    /// Rebuild both panes from `file`. `keepPlace` (a live change that is not
    /// a plain arrival) keeps the selection on its entry (`selectionAfterRebuild`);
    /// `pinned`: an edit just closed on it. Never under an open editor:
    /// applied once it closes.
    func rebuild(_ file: [HistoryEntry], keepPlace: Bool, pinned: Bool = false) {
        if editing != nil { stale = true; return }  // don't wipe an edit in progress
        cancelCopyClose()
        let selected = keepPlace && entries.indices.contains(targetIndex) ? entries[targetIndex] : nil
        targetIndex = HistoryLayout.selectionAfterRebuild(selected: selected, wasIndex: targetIndex, file: file, pinned: pinned)
        show(file)
    }

    /// Show `file` with the selection at `targetIndex`: empty state or panes,
    /// list, detail, footer.
    func show(_ file: [HistoryEntry]) {
        entries = file
        readHistorySize()
        let empty = entries.isEmpty
        emptyView.isHidden = !empty
        for v in [list, divider, detail] as [NSView] { v.isHidden = empty }
        if empty { hideNewChip() }
        let now = clock()
        list.show(entries, selected: targetIndex, now: now)
        showDetail()
        updateFooter()
    }

    /// history-size from xhisperrc (footer, empty state): re-read on every
    /// change, so an edited config shows without reopening.
    func readHistorySize() {
        historySize = Config.historySize(in: config())
        emptyView.set(title: "No dictations yet", body: HistoryLayout.emptyBody(size: historySize))
    }

    /// The right pane follows the selection.
    func showDetail() {
        let entry = entries.indices.contains(targetIndex) ? entries[targetIndex] : nil
        detail.show(entry, pasteAppName: pasteAppName, now: clock())
    }

    /// The paste target's name for the right pane's Paste; nil: Copy is the primary.
    var pasteAppName: String? { pasteTarget.map { $0.localizedName ?? "the app" } }

    // MARK: Live arrival (A7)

    /// The history file changed: new dictations on top are inserted (only
    /// their rows are built), keeping a moved selection on its entry
    /// (`targetAfterArrival`); anything else rebuilds in place. Waits while an
    /// editor is open, and while an arrival is still sliding in; `pinned`
    /// once an edit has closed on the selection (B2).
    func refreshFromFile(pinned: Bool = false) {
        guard editing == nil else { stale = true; return }
        if list.inTransition {
            stale = true
            retryPinned = retryPinned || pinned
            if !retryPending {
                retryPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self = self else { return }
                    self.retryPending = false
                    let pinned = self.retryPinned
                    self.retryPinned = false
                    if self.stale { self.refreshFromFile(pinned: pinned) }
                }
            }
            return
        }
        stale = false
        let file = HistoryStore.load(path)
        switch HistoryLayout.arrival(shown: entries, file: file) {
        case .same: return
        case .rebuild: rebuild(file, keepPlace: true, pinned: pinned)
        case let .insert(count, keep): insertArrivals(file, count: count, keep: keep, pinned: pinned)
        }
    }

    /// `count` new dictations on top, old rows past `keep` dropped. At the top
    /// of the list they slide in; scrolled down, the rows in view stay put and
    /// the "N new" chip counts them. The right pane follows the selection.
    func insertArrivals(_ file: [HistoryEntry], count: Int, keep: Int, pinned: Bool) {
        cancelCopyClose()
        targetIndex = HistoryLayout.targetAfterArrival(targetIndex, inserted: count, keep: keep, pinned: pinned)
        let motion = HistoryLayout.arrivalMotion(tabVisible: tab == .history, scrolled: list.isScrolled)
        entries = file
        readHistorySize()
        list.insert(file, count: count, keep: keep, selected: targetIndex, animated: motion.animated, now: clock())
        if motion.chip, count > 0 {
            newCount += count
            showNewChip()
        }
        showDetail()
        updateFooter()
    }

    /// "N new" in: 160 ms out, opacity and y −4 -> 0 (no move with Reduce Motion).
    func showNewChip() {
        newChip.setCount(newCount)
        guard !newChipShown else { return }
        newChipShown = true
        newChip.isHidden = false
        let rise: CGFloat = HistoryStyle.reduceMotion ? 0 : 4
        chipMotion?.stop()
        chipMotion = Tween(duration: 0.16, curve: .out, step: { [unowned self] e in
            self.newChip.alphaValue = e
            self.newChipTop.constant = 8 - rise * (1 - e)
        })
    }

    /// The chip goes when the list is back at the top (scrolled or clicked).
    func hideNewChip() {
        newCount = 0
        guard newChipShown else { return }
        newChipShown = false
        let alpha = newChip.alphaValue
        chipMotion?.stop()
        chipMotion = Tween(duration: 0.16, curve: .in, step: { [unowned self] e in
            self.newChip.alphaValue = alpha * (1 - e)
        }, done: { [unowned self] in
            if !self.newChipShown { self.newChip.isHidden = true; self.newChipTop.constant = 8 }
        })
    }

    // MARK: Keyboard (A9 §8)

    /// Tab and ⇧Tab flip the tab (not under an edit, and the editor never
    /// gets a tab character). On History ↩ acts on the selected entry and
    /// ↑/↓ move it; on Stats they do nothing. esc closes. While an entry is
    /// edited every other key belongs to the editor (esc cancels it there),
    /// Tab too while an input method is composing in it (its candidates).
    func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 48, event.modifierFlags.intersection([.command, .control]).isEmpty,  // Tab (positional)
           editing?.field.textView.hasMarkedText() != true {
            if !event.isARepeat { setTab(TabLogic.afterTabKey(tab, editing: editing != nil)) }
            return true
        }
        guard editing == nil else { return false }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        let onHistory = tab == .history
        switch event.keyCode {
        case 36, 76:  // Return, keypad Enter
            if onHistory && !event.isARepeat { activateTarget() }
            return true
        case 53:  // Escape
            closeAnimated()
            return true
        case 126: if onHistory { moveTarget(by: -1) }; return true  // ↑
        case 125: if onHistory { moveTarget(by: 1) }; return true   // ↓
        default: return false
        }
    }

    /// ↩: Paste the selected entry; with nowhere to paste, Copy it and close
    /// 500 ms after the check appears.
    func activateTarget() {
        guard !closing, !closingAfterCopy, entries.indices.contains(targetIndex) else { return }
        if pasteTarget != nil {
            pasteEntry(targetIndex)
        } else {
            closingAfterCopy = true
            copyEntry(targetIndex) { [weak self] in
                guard let self = self, self.closingAfterCopy else { return }  // cancelled meanwhile
                let close = DispatchWorkItem { [weak self] in self?.copyClose = nil; self?.closeAnimated() }
                self.copyClose = close
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: close)
            }
        }
    }

    /// Call off a pending ↩ copy-close (a raise, an edit, a refresh, a refused close).
    func cancelCopyClose() {
        copyClose?.cancel()
        copyClose = nil
        closingAfterCopy = false
    }

    /// ↑/↓: move the selection; the list keeps it in view, the right pane follows.
    func moveTarget(by delta: Int) {
        guard !closing, editing == nil else { return }
        let next = HistoryLayout.moveTarget(targetIndex, by: delta, count: entries.count)
        guard next != targetIndex else { return }
        select(next)
    }

    /// Select entry `index` (↑/↓ or a click in the list).
    func select(_ index: Int) {
        guard !closing, editing == nil, entries.indices.contains(index) else { return }
        retryPinned = false  // a held arrival no longer pins the old selection
        if index != targetIndex { cancelCopyClose() }  // ↩ copied the old one: stay open
        targetIndex = index
        list.select(index, reveal: true)
        showDetail()
        updateFooter()
    }

    // MARK: Copy, Paste, Edit

    /// Clipboard = the raw stored text; the right pane's Copy shows Copied
    /// (it shows the selected entry). `shown` runs once the check is in.
    func copyEntry(_ index: Int, shown: (() -> Void)? = nil) {
        guard editing == nil, !closing, entries.indices.contains(index) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entries[index].text, forType: .string)
        if index == targetIndex { detail.showCopied(shown: shown) } else { shown?() }
    }

    /// Paste (A9 §7, §8): clipboard = the raw text, the window fades out in
    /// 120 ms (curve in, opacity only) and orders out, ⌘V goes to the target
    /// at 160 ms, the old clipboard comes back 0.3 s later, then we quit.
    /// The non-activating panel never took the target's place at the front,
    /// so normally the keystroke can go at once.
    func pasteEntry(_ index: Int) {
        log("paste clicked: row \(index) of \(entries.count), editing \(editing != nil), closing \(closing), target \(pasteTarget?.bundleIdentifier ?? "none")")
        guard editing == nil, !closing, let target = pasteTarget, entries.indices.contains(index) else { return }
        let board = NSPasteboard.general
        let saved = board.string(forType: .string)
        board.clearContents()
        board.setString(entries[index].text, forType: .string)
        closing = true  // losing the key below must not start the close motion
        pasting = true
        motion?.stop()
        let alpha = window.alphaValue
        let start = CACurrentMediaTime()
        motion = Tween(duration: 0.12, curve: .in, step: { [unowned self] e in
            self.window.alphaValue = alpha * (1 - e)
        }, done: { [unowned self] in
            self.window.orderOut(nil)
            // ⌘V at 160 ms, and never sooner than 40 ms after the order-out
            // (a lagging fade): the window server must have dropped the panel.
            let wait = max(0.16 - (CACurrentMediaTime() - start), 0.04)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [unowned self] in
                self.sendPaste(to: target, restoring: saved)
            }
        })
    }

    func sendPaste(to target: NSRunningApplication, restoring saved: String?) {
        func post() {
            let rc = Paste.keystroke()
            if rc != 0 { log("paste: keystroke failed (\(rc == 2 ? "no Accessibility" : "no event source"))") }
            // The app reads the clipboard after the keystroke.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if let saved = saved {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(saved, forType: .string)
                }
                NSApp.terminate(nil)
            }
        }
        func isFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier }
        log("paste: target \(target.bundleIdentifier ?? "?"), front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"), we are active \(NSApp.isActive)")
        // Even with the target frontmost the keys are still ours (the panel
        // had them): its window must be made key again before ⌘V.
        if #available(macOS 14.0, *) { NSApp.yieldActivation(to: target) }
        handBackKeys(to: target)
        let deadline = Date().addingTimeInterval(1.5)
        func waitForFocus() {
            guard isFront() || Date() > deadline else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: waitForFocus)
                return
            }
            // A moment for its window to take the key focus back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [unowned self] in
                self.log("paste: ⌘V, front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
                post()
            }
        }
        waitForFocus()
    }

    /// Edit: the right pane's text becomes a field, its actions Save and
    /// Cancel, the other list rows dim, the footer shows the editor's keys.
    func editEntry(_ index: Int) {
        guard editing == nil, !closing, index == targetIndex, entries.indices.contains(index) else { return }
        cancelCopyClose()
        dismissToast()
        detail.beginEdit(delegate: self)
        guard let field = detail.editor else { return }
        editing = (entries[index], field, index)
        list.setDimmed(except: index, true)
        header.tabs.inert = true
        header.range.inert = true
        updateFooter()
        field.caretToEnd()
        window.makeFirstResponder(field.textView)
    }

    /// Editor keys (A9 §8), as text commands so input methods keep their own
    /// Return: ↩ Save, ⇧↩ or ⌥↩ a new line, esc Cancel. Tab, ⇧Tab and ⌥Tab
    /// type nothing: no tab character goes into a dictation.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if HistoryLayout.editorIgnoredCommands.contains(NSStringFromSelector(selector)) { return true }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let mods = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option]) ?? []
            if mods.isEmpty { finishEdit(save: true) } else { textView.insertNewlineIgnoringFieldEditor(nil) }
            return true
        case #selector(NSResponder.insertLineBreak(_:)):
            textView.insertNewlineIgnoringFieldEditor(nil)  // a plain newline, not U+2028
            return true
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            finishEdit(save: false)  // NSTextView would autocomplete
            return true
        default:
            return false
        }
    }

    /// Save or Cancel. A save writes the file first, then learns the changed
    /// words off the main thread; the toast says how it went. A failed write
    /// keeps the editor open (red border) so Retry can try the same text again.
    func finishEdit(save: Bool) {
        guard let (entry, field, index) = editing else { return }
        let newText = field.textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        var saved: HistoryEntry?
        if save && !newText.isEmpty && newText != entry.text {
            dismissToast()
            guard HistoryStore.update(path, entry: entry, newText: newText) else {
                field.failed = true
                showToast(.failed)
                return
            }
            saved = entry.with(text: newText)
            entries[index] = saved!
        } else if toastKind == .failed {
            dismissToast()
        }
        editing = nil
        if let saved = saved { list.updateRow(index, entry: saved) }
        // The actions follow today's paste target (a raise during the edit
        // may have changed it), so the primary and the footer's ↩ agree.
        detail.endEdit(showing: saved ?? entry, pasteAppName: pasteAppName)
        list.setDimmed(except: index, false)
        header.tabs.inert = false
        header.range.inert = false
        updateFooter()
        window.makeFirstResponder(nil)
        // Dictations that landed meanwhile come in now; the selection stays
        // on the edited entry (B2: pinned).
        if stale { refreshFromFile(pinned: true) }
        if let saved = saved {
            let old = entry.text
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let learned = HistoryController.learnFromEdit(old: old, new: saved.text)
                DispatchQueue.main.async {
                    guard let self = self, !self.closing else { return }
                    // Highlighted in the right pane while that entry is still the selected one.
                    if !learned.isEmpty, self.editing == nil, self.entries.indices.contains(self.targetIndex),
                       self.entries[self.targetIndex] == saved {
                        self.detail.highlightWords(learned)
                    }
                    // A later edit's "Could not save" (and its Retry) outranks this news.
                    if self.toastKind == .failed || self.editing?.field.failed == true { return }
                    if learned.isEmpty {
                        self.showToast(.saved)
                    } else {
                        self.showToast(.learned, words: learned)
                    }
                }
            }
        }
    }

    static var learnCommand: String {
        ProcessInfo.processInfo.environment["XHISPER_LEARN"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/bin/xhisper-learn"
    }

    /// `xhisper-learn diff`, text over stdin; the words it learned. Blocks up
    /// to 10 s: call it off the main thread.
    static func learnFromEdit(old: String, new: String) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: learnCommand)
        p.arguments = ["diff"]
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil,
              let body = try? JSONSerialization.data(withJSONObject: ["old": old, "new": new]) else { return [] }
        try? input.fileHandleForWriting.write(contentsOf: body)  // EPIPE if it died: ignored
        try? input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(10)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { p.terminate(); return [] }
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return out.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The toast's Unlearn: `xhisper-learn remove W…` (the words only, as the
    /// pill does), off the main thread, then "Unlearned W".
    func unlearn(_ words: [String]) {
        toast?.chip?.inert = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var ok = false
            let p = Process()
            p.executableURL = URL(fileURLWithPath: HistoryController.learnCommand)
            p.arguments = ["remove"] + words
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let deadline = Date().addingTimeInterval(5)
                while p.isRunning && Date() < deadline { usleep(20_000) }
                if p.isRunning { p.terminate() } else { ok = p.terminationStatus == 0 }
            }
            DispatchQueue.main.async {
                guard let self = self, !self.closing else { return }
                self.showToast(.unlearned, words: words, failed: !ok)
            }
        }
    }

    // MARK: Toasts (A4)

    /// Show a toast, replacing any other: Saved (1.8 s), Learned + Unlearn
    /// (3.5 s, paused while hovered), Could not save + Retry (6 s or the next
    /// action), Unlearned (1.8 s). In 200 ms out (y +8 -> 0, fade).
    func showToast(_ kind: HistoryLayout.Toast, words: [String] = [], failed: Bool = false) {
        dismissToast(animated: false)
        let regular = HistoryStyle.font(12), bold = HistoryStyle.font(12, .semibold)
        func plain(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: regular, .foregroundColor: HistoryStyle.inkLabel])
        }
        func word(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: bold, .foregroundColor: HistoryStyle.inkPrimary])
        }
        func list(_ prefix: String) -> NSAttributedString {
            let t = NSMutableAttributedString(attributedString: plain(prefix))
            for (i, w) in words.enumerated() {
                if i > 0 { t.append(plain(", ")) }
                t.append(word(w))
            }
            return t
        }
        let check = HistoryStyle.symbol("checkmark", 12, .bold)
        let warning = HistoryStyle.symbol("exclamationmark.triangle", 12, .semibold)
        let view: ToastView
        switch kind {
        case .saved:
            view = ToastView(icon: check, tint: HistoryStyle.success, text: plain("Saved"), chip: nil)
        case .learned:
            let chip = ToastChip("Unlearn")
            chip.action = { [unowned self] in self.unlearn(words) }
            view = ToastView(icon: check, tint: HistoryStyle.success, text: list("Learned: "), chip: chip)
        case .failed:
            let chip = ToastChip("Retry")
            chip.action = { [unowned self] in self.finishEdit(save: true) }
            let text = NSAttributedString(string: "Could not save",
                                          attributes: [.font: HistoryStyle.font(12, .medium), .foregroundColor: HistoryStyle.error])
            view = ToastView(icon: warning, tint: HistoryStyle.error, text: text, chip: chip)
        case .unlearned:
            view = failed
                ? ToastView(icon: warning, tint: HistoryStyle.error,
                            text: NSAttributedString(string: "Could not unlearn", attributes: [
                                .font: HistoryStyle.font(12, .medium), .foregroundColor: HistoryStyle.error]), chip: nil)
                : ToastView(icon: nil, tint: nil, text: list("Unlearned "), chip: nil)
        }
        if kind == .learned {
            view.onHover = { [unowned self, unowned view] in if self.toast === view { self.toastHovered($0) } }
        }
        // Centred on the right pane, 12 above its action row; part of the
        // History tab, so it hides with it.
        historyPane.addSubview(view)
        let bottom = view.bottomAnchor.constraint(equalTo: detail.actionsTop, constant: -12)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: detail.centerXAnchor),
            view.widthAnchor.constraint(lessThanOrEqualTo: detail.widthAnchor, constant: -32),
            bottom,
        ])
        toast = view
        toastKind = kind
        toastBottom = bottom
        NSAccessibility.post(element: window as Any, notification: .announcementRequested,
                             userInfo: [.announcement: view.message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let rise: CGFloat = HistoryStyle.reduceMotion ? 0 : 8
        toastMotion = Tween(duration: 0.2, curve: .out, step: { e in
            view.alphaValue = e
            bottom.constant = -12 + rise * (1 - e)
        })
        holdToast(HistoryLayout.toastHold(kind))
    }

    func holdToast(_ seconds: Double) {
        toastHold?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.dismissToast() }
        toastHold = hide
        toastRemaining = seconds
        toastDeadline = Date().addingTimeInterval(seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: hide)
    }

    /// Learned holds while the pointer is on it, then runs out what was left.
    func toastHovered(_ inside: Bool) {
        guard toast != nil else { return }
        if inside {
            guard toastHold != nil else { return }  // already paused
            toastHold?.cancel()
            toastHold = nil
            toastRemaining = max(0, toastDeadline.timeIntervalSinceNow)
        } else if toastHold == nil {
            holdToast(max(0.6, toastRemaining))
        }
    }

    /// Toast out: 180 ms, curve in, fade.
    func dismissToast(animated: Bool = true) {
        toastHold?.cancel()
        toastHold = nil
        toastMotion?.stop()
        toastMotion = nil
        if let leaving = leavingToast { leaving.motion.stop(); leaving.view.removeFromSuperview(); leavingToast = nil }
        guard let view = toast else { return }
        toast = nil
        toastKind = nil
        toastBottom = nil
        guard animated else { view.removeFromSuperview(); return }
        let alpha = view.alphaValue
        let motion = Tween(duration: 0.18, curve: .in, step: { e in view.alphaValue = alpha * (1 - e) },
                           done: { [weak self] in
            view.removeFromSuperview()
            if self?.leavingToast?.view === view { self?.leavingToast = nil }
        })
        leavingToast = (view, motion)
    }

    // MARK: Size, placement, motion

    func savedSize() -> NSSize {
        let s = NSSizeFromString(UserDefaults.standard.string(forKey: sizeKey) ?? "")
        return HistoryLayout.restoredSize(s.width > 0 && s.height > 0 ? s : nil)
    }

    /// Only the size is kept: the position is recomputed on every open.
    func saveSize() {
        UserDefaults.standard.set(NSStringFromSize(window.frame.size), forKey: sizeKey)
    }

    /// Scale the card about its bottom centre (the open motion's 0.98 -> 1).
    func setCardScale(_ s: CGFloat) {
        guard let layer = card.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if s == 1 {
            layer.transform = CATransform3DIdentity
        } else {
            // The transform pivots on the anchor point; move the pivot to the bottom centre.
            let b = layer.bounds
            let anchor = CGPoint(x: b.minX + layer.anchorPoint.x * b.width, y: b.minY + layer.anchorPoint.y * b.height)
            let bottom = layer.contentsAreFlipped() ? b.maxY : b.minY
            let d = CGPoint(x: b.midX - anchor.x, y: bottom - anchor.y)
            var t = CATransform3DMakeTranslation(d.x, d.y, 0)
            t = CATransform3DScale(t, s, s, 1)
            t = CATransform3DTranslate(t, -d.x, -d.y, 0)
            layer.transform = t
        }
        CATransaction.commit()
    }

    /// Give the panel the keys. It is non-activating, so the user's app stays
    /// frontmost; activation is only for launches that are not the pill's, and
    /// as a fallback when AppKit would not make the panel key.
    func bringToFront(activate: Bool) {
        // A dictation is running: show, but leave the keys (and the front) to the user's app.
        if awaitingKey { window.orderFrontRegardless(); return }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.async { [unowned self] in
            guard !self.window.isKeyWindow, !self.closing, !self.awaitingKey else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.window.makeKeyAndOrderFront(nil)
        }
    }

    /// Open (A8): 220 ms after 40, curve out; rise 24 pt, fade in, card 0.98 -> 1
    /// from its bottom centre. Reduce Motion keeps the fade only.
    func presentAnimated() {
        let mouse = NSEvent.mouseLocation
        // No display at all (lid closed, headless): nothing to show on.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
                ?? NSScreen.screens.first else { NSApp.terminate(nil); return }
        let visible = screen.visibleFrame
        let frame = HistoryLayout.frame(size: savedSize(), visible: visible)
        window.maxSize = HistoryLayout.maxSize(visible: visible)
        let rise: CGFloat = HistoryStyle.reduceMotion ? 0 : 24
        window.setFrame(NSRect(x: frame.minX, y: frame.minY - rise, width: frame.width, height: frame.height), display: false)
        window.alphaValue = 0
        card.layoutSubtreeIfNeeded()
        setCardScale(rise > 0 ? 0.98 : 1)
        bringToFront(activate: activateOnOpen)
        motion?.stop()
        motion = Tween(duration: 0.22, delay: 0.04, curve: .out, step: { [unowned self] e in
            self.window.alphaValue = e
            self.window.setFrameOrigin(NSPoint(x: frame.minX, y: frame.minY - rise * (1 - e)))
            if rise > 0 { self.setCardScale(0.98 + 0.02 * e) }
        }, done: { [unowned self] in
            self.setCardScale(1)
            self.window.invalidateShadow()
        })
    }

    /// Close (A8): 160 ms, curve in; fade out and drop 12 pt, then quit.
    /// `handBack`: give the keys back to the user's app (esc, ×, ↩, a new
    /// dictation); not when the user clicked elsewhere, which chose its own window.
    func closeAnimated(handBack: Bool = true) {
        guard !closing else { return }
        if let edit = editing {
            // Never close over unsaved changes (×, Cmd+W); esc cancels the edit first.
            if edit.field.textView.string.trimmingCharacters(in: .whitespacesAndNewlines) != edit.entry.text {
                NSSound.beep()
                cancelCopyClose()
                return
            }
            editing = nil  // an untouched editor just goes with the window
        }
        closing = true
        motion?.stop()
        let origin = window.frame.origin
        let alpha = window.alphaValue
        let drop: CGFloat = HistoryStyle.reduceMotion ? 0 : 12
        motion = Tween(duration: 0.16, curve: .in, step: { [unowned self] e in
            self.window.alphaValue = alpha * (1 - e)
            self.window.setFrameOrigin(NSPoint(x: origin.x, y: origin.y - drop * e))
        }, done: { [unowned self] in
            self.window.orderOut(nil)
            if handBack && self.everKey { self.handBackKeys(to: self.returnApp) }
            NSApp.terminate(nil)
        })
    }

    func windowDidBecomeKey(_ notification: Notification) { everKey = true }

    /// A click elsewhere closes the window, except over an edit in progress.
    func windowDidResignKey(_ notification: Notification) {
        guard everKey, !closing, editing == nil, !awaitingKey else { return }
        closeAnimated(handBack: false)
    }

    func windowDidResize(_ notification: Notification) {
        window.invalidateShadow()
    }

    /// A second launch: SIGUSR1 asks for History, SIGUSR2 for Stats. The
    /// window comes back with the newest selected and shows the tab asked
    /// for, unless an edit is open.
    func raise(asking asked: WindowTab) {
        guard !pasting else { return }  // on its way out with a paste: let it finish
        cancelCopyClose()
        // Opened again from another app: Paste now goes there.
        // (Not when the front app is us, or the launch that just signalled us.)
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(),
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            pasteTarget = HistoryController.findPasteTarget(pid: nil)
            returnApp = HistoryController.userApp(pid: nil)
        }
        populate()
        // Asked for while a dictation runs (History chip on its pill): show
        // without the keys until it has pasted. Not over an edit, where
        // dictating into the open editor is the point.
        if let live = Pipeline.current(), editing == nil {
            pipeline = live
            holdKey()
        }
        if closing && window.isVisible {
            // Asked again while fading out: come back instead of quitting.
            closing = false
            presentAnimated()
        } else if !closing {
            bringToFront(activate: activateOnOpen)
        }
        setTab(TabLogic.afterRaise(tab, asked: asked, editing: editing != nil))
    }

    /// Give the keys up until the running dictation has pasted: a key panel
    /// would take its ⌘V (it never activates, so the user's app looks frontmost).
    func holdKey() {
        log("dictation running: window shown without the keys")
        awaitingKey = true
        window.keyAllowed = false
        if window.isKeyWindow {
            // Ordering out hands the keys back to the active app's window.
            window.orderOut(nil)
            window.orderFrontRegardless()
        }
    }

    /// Every 0.25 s: a dictation starting closes the window (unless an entry
    /// is being edited); one finishing hands the keys to a window shown during it.
    /// A recording lasts far longer than that before its paste.
    func watchPipeline() {
        let now = Pipeline.current()
        let change = Pipeline.change(was: pipeline, now: now)
        pipeline = now
        guard !closing else { return }
        switch change {
        case .started:
            log("dictation started")
            if editing == nil { closeAnimated() }
        case .finished:
            log("dictation finished, awaiting keys \(awaitingKey)")
            guard awaitingKey else { return }
            awaitingKey = false
            window.keyAllowed = true
            bringToFront(activate: activateOnOpen)
        case .none:
            break
        }
    }
}

enum HistoryApp {
    static func main(_ args: [String]) -> Int32 {
        // A check, not a window: before the single-instance test, so it never
        // signals the open window, and it writes no pid file. Only from
        // XHISPER_HISTORY_FILE, never the user's real dictations.
        switch HistoryLayout.snapshotRequest(args, env: ProcessInfo.processInfo.environment) {
        case .usage?:
            FileHandle.standardError.write(Data("usage: XHISPER_HISTORY_FILE=FILE [XHISPER_STATS_FILE=FILE] Xhisper history --snapshot PNG [--now YYYY-MM-DDTHH:MM:SS+ZZZZ] [--stats [--range 7|30|all]]\n".utf8))
            return 2
        case let .run(file, now)?:
            return snapshot(to: file, now: now ?? Date(), tab: TabLogic.initial(args: args), range: TabLogic.range(args: args))
        case nil:
            break
        }
        let tab = TabLogic.initial(args: args)
        // A second launch raises the open window instead of opening another,
        // on the tab it asks for.
        if let pid = readPid(pidFile), pid != getpid(), isAlive(pid),
           processArgs(pid).dropFirst().first == "history" {
            kill(pid, tab == .stats ? SIGUSR2 : SIGUSR1)
            return 0
        }
        // Before the pid file names us: a raise signal arriving early must
        // not take the default action (quit).
        signal(SIGUSR1, SIG_IGN)
        signal(SIGUSR2, SIG_IGN)
        writePid(pidFile)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = HistoryController()
        // Before anything activates us: the focused field is the user's.
        let handed = ProcessInfo.processInfo.environment["XHISPER_PASTE_PID"].flatMap { pid_t($0) }
        controller.pasteTarget = HistoryController.findPasteTarget(pid: handed)
        controller.returnApp = HistoryController.userApp(pid: handed)
        controller.log("open: handed pid \(handed.map(String.init) ?? "none"), paste target \(controller.pasteTarget?.bundleIdentifier ?? "none"), return app \(controller.returnApp?.bundleIdentifier ?? "none")")
        // The pill's launch hands a pid over and comes through `open -g`: no activation.
        controller.activateOnOpen = handed == nil
        controller.tab = tab
        app.delegate = controller
        signal(SIGPIPE, SIG_IGN)  // a dying xhisper-learn must not take the window down
        let raise = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        raise.setEventHandler { controller.raise(asking: .history) }
        raise.resume()
        let raiseStats = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        raiseStats.setEventHandler { controller.raise(asking: .stats) }
        raiseStats.resume()
        withExtendedLifetime((controller, raise, raiseStats)) { app.run() }
        return 0
    }

    /// `history --snapshot FILE [--now STAMP] [--stats [--range 7|30|all]]`:
    /// the card at the default size, drawn once into a PNG at 2x, from
    /// `XHISPER_HISTORY_FILE` (required; with `--stats`, `XHISPER_STATS_FILE`
    /// too, read here on the spot), on `tab`, Stats on `range`.
    /// The window is never ordered in; no keys, no paste target (the
    /// primary is Copy), no pid file, no signal, no log line. 1 when the file
    /// cannot be written.
    static func snapshot(to file: String, now: Date, tab: WindowTab, range: StatsRange) -> Int32 {
        _ = NSApplication.shared
        let controller = HistoryController()
        controller.clock = { now }
        controller.config = { "" }  // defaults, never the user's xhisperrc
        controller.tab = tab
        controller.statsRange = range
        // Only on Stats, where XHISPER_STATS_FILE is set: never the real file.
        if tab == .stats { controller.statsLines = StatsStore.load(controller.statsPath) }
        controller.makeWindow()
        controller.populate()
        guard let root = controller.window.contentView else { return 1 }
        root.layoutSubtreeIfNeeded()
        let size = root.bounds.size
        // App icons load their pixels lazily: draw once, let them arrive, then draw for real.
        if let warm = root.bitmapImageRepForCachingDisplay(in: root.bounds) { root.cacheDisplay(in: root.bounds, to: warm) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        rep.size = size  // 2 pixels a point, like a Retina window
        root.cacheDisplay(in: root.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: file))) != nil else {
            FileHandle.standardError.write(Data("cannot write \(file)\n".utf8))
            return 1
        }
        return 0
    }
}
