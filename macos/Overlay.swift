import AppKit

// Port of xhisper-notify: the "wave pill" at the bottom centre, as a
// non-activating panel that never takes focus. Look and motion follow design
// B1 / B2 (geometry, timings and the bar maths in PillLayout.swift, in
// points); the one-overlay-at-a-time rules match the GTK version.

private func srgb(_ r: Double, _ g: Double, _ b: Double, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
private let surface = srgb(26, 26, 26, 0.93)
private let edge = NSColor(white: 1, alpha: 0.08)
private let inkPrimary = srgb(237, 232, 217)          // bars, chip label, learned word
private let inkLabel = (r: 204.0, g: 199.0, b: 186.0)  // label, at 0.9 (Cancelled 0.62)
private let success = srgb(150, 200, 140)
private let chipFill = (rest: 0.12, hover: 0.22, pressed: 0.30)
private let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
private let chipFont = NSFont.systemFont(ofSize: 11, weight: .medium)
private let learnedFont = NSFont.systemFont(ofSize: 13)
private let learnedWordFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

private let stateLabels = ["recording": "Recording", "transcribing": "Transcribing", "editing": "Editing",
                           "done": "Done", "silent": "No sound", "error": "Failed",
                           "cancelled": "Cancelled", "learned": "Learned", "copied": "Copied. Paste it anywhere"]
/// Fresh pills that carry the History chip (one updated in place keeps the
/// chip it had while recording).
private let historyStates: Set<String> = ["recording", "silent", "error", "cancelled", "copied"]
/// States that update the pill already on screen instead of replacing it: one
/// pill per dictation, no new slide-in for every stage (user, 2026-10-14: "too
/// many pop-ups"; a pill that shrank into a second look was not liked either).
/// The recording pill keeps its size, place and History chip; its text and bars
/// change. done just lets it go — no Done pill. learned still replaces it, and
/// silent/error/cancelled/copied do when no dictation pill is there to take them.
let inPlaceStates: Set<String> = ["transcribing", "editing", "done", "silent", "error", "cancelled", "copied"]
private let env = ProcessInfo.processInfo.environment

private func hasHistory() -> Bool {
    ((try? FileManager.default.attributesOfItem(atPath: HistoryStore.defaultPath())[.size] as? Int) ?? 0) > 0
}

private func learnCommand() -> String {
    env["XHISPER_LEARN"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/bin/xhisper-learn"
}

private func now() -> Double { ProcessInfo.processInfo.systemUptime }

/// Open the history window. Through LaunchServices when we run from the
/// bundle: a window spawned directly by a background process cannot take
/// focus on macOS 14+, and the window needs keys (Enter copies, Escape closes).
/// `-g` keeps LaunchServices from activating Xhisper: the window is a
/// non-activating panel that takes the keys itself, so the user's app stays
/// frontmost and Paste lands there without switching apps.
/// `stats`: open on the Stats tab (`history --stats`; an open window switches
/// to Stats on its SIGUSR2).
func launchHistory(stats: Bool = false) {
    // The app the user was typing in (this pill never takes focus): the
    // window offers Paste into it.
    if let front = NSWorkspace.shared.frontmostApplication {
        setenv("XHISPER_PASTE_PID", String(front.processIdentifier), 1)
    }
    let env = ProcessInfo.processInfo.environment
    let args = stats ? ["history", "--stats"] : ["history"]
    let bundle = Bundle.main.bundlePath
    if bundle.hasSuffix(".app") {
        var argv = ["/usr/bin/open", "-g", "-n", "-a", bundle]
        for key in ["XHISPER_HISTORY_FILE", "XHISPER_STATS_FILE", "XHISPER_LEARN", "XHISPER_RUNTIME_DIR", "XHISPER_PASTE_PID"] {
            if let v = env[key], !v.isEmpty { argv += ["--env", "\(key)=\(v)"] }
        }
        spawnDetached(argv + ["--args"] + args)
    } else {
        spawnDetached([CommandLine.arguments[0]] + args)
    }
}

final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PillView: NSView {
    unowned let pill: Pill
    init(pill: Pill, frame: NSRect) { self.pill = pill; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }  // same top-left coordinates as cairo and the CSS
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.clear(bounds)
        // The pill sits inside the shadow margin, with the pocket's room above it.
        cg.translateBy(x: PillLayout.shadowMargin, y: pill.topInset)
        pill.draw(cg)
    }
    // A backup for the event monitors: tracking areas reach a non-key window too.
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { pill.pointerMoved() }
    override func mouseExited(with event: NSEvent) { pill.pointerMoved() }
    override func mouseMoved(with event: NSEvent) { pill.pointerMoved() }
    override func mouseDown(with event: NSEvent) { pill.mouseDown(at: pillPoint(event)) }
    override func mouseUp(with event: NSEvent) { pill.mouseUp() }
    private func pillPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x - PillLayout.shadowMargin, y: p.y - pill.topInset)
    }
}

/// The label slot: a word, the three working dots or not, its opacity.
struct PillLabel: Equatable {
    var text: String
    var dots: Bool
    var alpha: CGFloat
}

final class Pill {
    private(set) var state: String
    let learned: Bool
    var notice: String  // the learned pill's text ("Learned: W", then "Unlearned: W")
    let unlearn: [String]
    var unlearned = false
    var showChip: Bool
    let chipLabel: String
    let pillWidth: CGFloat
    var chipRect = CGRect.zero, hitRect = CGRect.zero
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let wavPath: String
    let startTime = now()

    var label: PillLabel
    var oldLabel: PillLabel?
    var labelStart = -1.0
    /// Copied (clipboard fallback): the check and message's opacity, 0...1.
    var message: PillTween

    var meter = LevelMeter(bars: PillLayout.barCount)
    var live = false  // true once the recording yields audio
    var lastPush = Date.distantPast
    var heightsFrom: [CGFloat]?  // frozen bars easing into the state's own
    var heightsStart = 0.0, heightsSeconds = 0.0
    var barAlpha: PillTween
    var coralMix: PillTween  // 0 = ink, 1 = coral
    // Bar colours from the app's icon (pill-app-colors): barsFrom crossfades
    // into barsTo on an app switch; paletteMix is 0 (ink) outside the states
    // that show them.
    var barsFrom = Array(repeating: IconPalette.ink, count: PillLayout.barCount)
    var barsTo = Array(repeating: IconPalette.ink, count: PillLayout.barCount)
    var barsTween = PillTween(1)
    var paletteMix: PillTween

    var chip: PillTween
    var chipHover = false, chipPressed = false
    var lastFlagCheck = -Double.infinity
    var pointerInside = false

    // The frontmost app: its icon in a pocket over the bars (pill-app-icon),
    // its colours on the bars (pill-app-colors).
    let iconOn: Bool
    let colorsOn: Bool
    let topInset: CGFloat  // pill top below the view's top: the shadow, plus the pocket's room
    var appID: String?
    var icon: NSImage?
    var oldIcon: NSImage?  // shown until the first half of a swap is over
    var swapStart = -Double.infinity
    var pocket = PillTween(0)  // the rise, in points
    var lastAppLook = -Double.infinity
    /// Per bundle id: its icon and the bar colours sampled from it once (nil: ink).
    var appCache: [String: (image: NSImage?, palette: [IconPalette.RGB]?)] = [:]

    /// sinking keeps phaseStart: the pill still stands in its entry pose.
    var phase = PillPhase.shown
    var phaseStart = 0.0
    var closeGeneration = 0

    var panel: PillPanel?
    var view: PillView!
    var origin = NSPoint.zero  // the pill's bottom-left at rest, screen coordinates
    var monitors: [Any] = []
    var timer: Timer?

    var isLeaving: Bool { phase.isLeaving }
    /// No sound / Failed / Learned / Copied wait for the pointer to leave. A
    /// dictation pill goes at once (the user's attention is on the pasted
    /// text), and so does Cancelled: a quiet acknowledgement of Escape.
    var holdsUnderPointer: Bool { ["silent", "error", "learned", "copied"].contains(state) && !unlearned }

    init(state: String, label custom: String?, unlearn: [String]) {
        self.state = state
        self.unlearn = unlearn
        learned = state == "learned"
        notice = custom ?? stateLabels[state] ?? state
        // "History" on dictation pills, "Unlearn" on a learned pill.
        let chipText = learned ? "Unlearn" : "History"
        chipLabel = chipText
        showChip = learned ? !unlearn.isEmpty : historyStates.contains(state) && hasHistory()
        wavPath = env["XHISPER_RECORDING"] ?? Runtime.path("xhisper.wav")
        // Copied draws its message instead of the label: the label slot is empty.
        let message = PillLayout.showsMessage(state)
        label = PillLabel(text: message ? "" : custom ?? stateLabels[state] ?? state,
                          dots: state == "transcribing" || state == "editing", alpha: PillLayout.labelAlpha(state))
        self.message = PillTween(message ? 1 : 0)
        barAlpha = PillTween(Double(PillLayout.barAlpha(state)))
        coralMix = PillTween(state == "error" ? 1 : 0)
        chip = PillTween(chipFill.rest)
        iconOn = PillPocket.shows(state: state) && PillPocket.enabled(env["XHISPER_PILL_APP_ICON"])
        colorsOn = PillPocket.shows(state: state) && PillPocket.enabled(env["XHISPER_PILL_APP_COLORS"])
        paletteMix = PillTween(colorsOn && PillLayout.usesPalette(state) ? 1 : 0)
        topInset = PillLayout.topInset(pocket: iconOn)

        let chipW = PillLayout.chipWidth(labelWidth: (chipText as NSString).size(withAttributes: [.font: chipFont]).width)
        if state == "learned" {
            let checkW = checkImage.map { $0.size.width } ?? 0
            pillWidth = PillLayout.learnedWidth(check: checkW, text: Pill.noticeText(notice).size().width,
                                                chipWidth: unlearn.isEmpty ? nil : chipW)
        } else {
            pillWidth = PillLayout.width
        }
        chipRect = PillLayout.chipRect(pillWidth: pillWidth, chipWidth: chipW)
        hitRect = PillLayout.hitRect(pillWidth: pillWidth, chip: chipRect)
        let m = PillLayout.shadowMargin
        view = PillView(pill: self, frame: NSRect(x: 0, y: 0, width: pillWidth + 2 * m, height: PillLayout.height + m + topInset))
    }

    /// Put the panel on screen and start the clock: bottom centre of the
    /// pointer's screen, 55 above the Dock.
    func show(timeoutMs: Int) {
        let mouse = NSEvent.mouseLocation
        // No display at all (lid closed, headless): nothing to show on.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
                ?? NSScreen.screens.first else { Overlay.quit() }
        let visible = screen.visibleFrame
        origin = NSPoint(x: (visible.midX - pillWidth / 2).rounded(), y: visible.minY + HistoryLayout.bottomGap)
        let m = PillLayout.shadowMargin
        let p = PillPanel(contentRect: NSRect(x: origin.x - m, y: origin.y - m - PillMotion.entrySlide,
                                              width: view.frame.width, height: view.frame.height),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false  // drawn in the view (two shadows, the system one is one)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        // Clicks go through to the app below, except on the chip (pointerMoved).
        p.ignoresMouseEvents = true
        p.acceptsMouseMovedEvents = true
        p.alphaValue = 0
        p.contentView = view
        panel = p
        phaseStart = now()
        // Place it and order it front before the first look at the app: loading
        // and sampling an icon takes 25-50 ms, and the first frame must not wait.
        // The timer's first tick looks (the pill is still near alpha 0 then, and
        // the colours crossfade in from ink anyway).
        tick(lookAtApp: false)
        p.orderFrontRegardless()

        // Global monitors see moves over other apps (no Accessibility needed for
        // mouse events); the local one sees them once the chip takes the clicks.
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [unowned self] _ in
            self.pointerMoved()
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [unowned self] e in
            self.pointerMoved(); return e
        }) { monitors.append(l) }

        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [unowned self] _ in self.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if let delay = PillLayout.closeDelay(state: state, timeoutMs: timeoutMs) { scheduleClose(after: delay) }
        // Last line of defence: no pill may outlive the pipeline that spawned it.
        let maxLife = Int(env["XHISPER_OVERLAY_MAX_SECONDS"] ?? "900") ?? 900
        if maxLife > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(maxLife)) { Overlay.quit() } }
    }

    func teardown() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        timer?.invalidate()
    }

    // MARK: State

    /// A later stage of the same dictation, applied to this pill where it stands:
    /// no new window, no slide-in, no resize. See `inPlaceStates`. false when
    /// this pill cannot take it (another kind of pill, or one on its way out).
    func update(to next: String, timeoutMs: Int) -> Bool {
        guard !isLeaving, PillLayout.accepts(from: state, to: next) else { return false }
        if next == "done" { startClose(); return true }
        if next == state || (state == "editing" && next == "transcribing") { return true }
        let t = now()
        let wave: Set<String> = ["transcribing", "editing"]
        // Freeze the bars where they stand and ease them into the new state's
        // (wave to wave needs nothing: the wave just goes on).
        if !(wave.contains(state) && wave.contains(next)) {
            heightsFrom = (0..<PillLayout.barCount).map { barHeight($0, t) }
            heightsStart = t
        }
        let seconds = PillLayout.transitionSeconds(to: next)
        heightsSeconds = seconds.heights
        barAlpha = barAlpha.retarget(Double(PillLayout.barAlpha(next)), at: t, duration: seconds.alpha)
        coralMix = coralMix.retarget(next == "error" ? 1 : 0, at: t, duration: seconds.alpha)
        paletteMix = paletteMix.retarget(colorsOn && PillLayout.usesPalette(next) ? 1 : 0, at: t, duration: seconds.alpha)
        state = next
        let showsMessage = PillLayout.showsMessage(next)
        setLabel(PillLabel(text: showsMessage ? "" : stateLabels[next] ?? next, dots: wave.contains(next), alpha: PillLayout.labelAlpha(next)), at: t)
        if showsMessage {
            // Copied: the check and message fade in as the old word fades out;
            // the pocket sinks with its icon (the text did not land in that app).
            message = message.retarget(1, at: t, duration: PillMotion.labelSeconds)
            if iconOn {
                pocket = reduceMotion ? PillTween(0) : pocket.retarget(0, at: t, duration: PillMotion.pocketSinkSeconds, curve: .in)
            }
        }
        if let delay = PillLayout.closeDelay(state: next, timeoutMs: timeoutMs) { scheduleClose(after: delay) }
        view.needsDisplay = true
        return true
    }

    private func setLabel(_ next: PillLabel, at t: Double) {
        guard next != label else { return }
        oldLabel = label
        label = next
        labelStart = t
    }

    /// Only the latest schedule counts (a final state replaces any earlier one).
    func scheduleClose(after seconds: Double) {
        closeGeneration += 1
        let generation = closeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.closeGeneration == generation { self?.startClose() }
        }
    }

    func startClose() {
        if isLeaving { return }
        // Never slide away from under the pointer: the user may be reaching for the chip.
        if pointerInside && holdsUnderPointer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.startClose() }
            return
        }
        let t = now()
        let rise = iconOn ? CGFloat(pocket.value(at: t)) : 0
        let delay = PillMotion.exitDelay(rise: rise, reduceMotion: reduceMotion)
        guard delay > 0 else {
            // Hold the pocket where it is: one still waiting to rise must not
            // come up while the pill leaves.
            pocket = PillTween(Double(rise))
            startExit()
            return
        }
        // Sink the pocket first, then the usual exit. The chip stays live
        // meanwhile (pointerMoved keeps its hit area): the pill is still opaque.
        phase = .sinking
        pocket = pocket.retarget(0, at: t, duration: delay, curve: .in)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            // A chip click during the sink rose into History instead.
            guard let self = self, case .sinking = self.phase else { return }
            self.startExit()
        }
    }

    private func startExit() {
        let t = now()
        phase = .closing(pose(at: t))
        phaseStart = t
        panel?.ignoresMouseEvents = true
        DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.exitSeconds) { Overlay.quit() }
    }

    // MARK: App

    static let ownBundleID = Bundle.main.bundleIdentifier ?? "io.github.abszar.xhisper"

    /// Look at the frontmost app: at once, then every appPollSeconds while the
    /// dictation runs (a final state looks once).
    func followApp(at t: Double) {
        // Copied never looks again: its pocket is sinking, its colours gone.
        guard iconOn || colorsOn, !PillLayout.showsMessage(state) else { return }
        if lastAppLook > -Double.infinity {
            guard t - lastAppLook >= PillMotion.appPollSeconds, PillLayout.updatableStates.contains(state),
                  !isLeaving else { return }
        }
        lastAppLook = t
        let own = Pill.ownBundleID
        if let next = PillPocket.nextApp(current: appID, front: AppIcon.frontmost(excluding: own)?.bundleID, own: own) {
            setApp(next, at: t, animated: true)
        }
    }

    /// Show `bundleID`'s icon: the first one rises with the entry, a later one
    /// swaps (old icon dips, new grows), an app without one sinks the pocket.
    /// The bars take its colours (ink when it has none). Not animated (the
    /// snapshot): the pocket stands up and the colours change at once.
    func setApp(_ bundleID: String, at t: Double, animated: Bool) {
        guard bundleID != Pill.ownBundleID else { return }  // never Xhisper's own icon
        appID = bundleID
        let look = appLook(bundleID)
        let still = reduceMotion || !animated
        if colorsOn {
            setBars(look.palette ?? Array(repeating: IconPalette.ink, count: PillLayout.barCount), at: t, still: still)
        }
        guard iconOn else { return }
        let height = Double(PillLayout.pocketHeight)
        guard let image = look.image else {
            // Sink with the old icon still in it.
            if icon != nil && pocket.to > 0 {
                pocket = still ? PillTween(0) : pocket.retarget(0, at: t, duration: PillMotion.pocketSinkSeconds, curve: .in)
            }
            return
        }
        if icon == nil {
            icon = image
            pocket = still ? PillTween(height) : PillMotion.pocketRise(entryStart: phaseStart, now: t, reduceMotion: reduceMotion)
        } else if pocket.to == 0 {
            // Sunk for an app without icon: rise again from where it is.
            icon = image
            pocket = still ? PillTween(height) : pocket.retarget(height, at: t, duration: PillMotion.pocketRiseSeconds, curve: .out)
        } else {
            oldIcon = still ? nil : icon
            icon = image
            swapStart = still ? -Double.infinity : t
        }
    }

    /// Crossfade from the colours on screen now to `target`, starting when the
    /// swapping icon turns over.
    private func setBars(_ target: [IconPalette.RGB], at t: Double, still: Bool) {
        if still {
            barsFrom = target
            barsTo = target
            barsTween = PillTween(1)
            return
        }
        let p = barsTween.value(at: t)
        barsFrom = (0..<PillLayout.barCount).map { IconPalette.mix(barsFrom[$0], barsTo[$0], p) }
        barsTo = target
        barsTween = PillTween(from: 0, to: 1, start: t + PillMotion.iconSwapSeconds, duration: PillMotion.colorSeconds)
    }

    private func appLook(_ bundleID: String) -> (image: NSImage?, palette: [IconPalette.RGB]?) {
        if let cached = appCache[bundleID] { return cached }
        let image = AppIcon.image(bundleID: bundleID)
        let palette = colorsOn ? image.flatMap(iconPixels).flatMap { IconPalette.sample(rgba: $0) } : nil
        appCache[bundleID] = (image, palette)
        return (image, palette)
    }

    // MARK: Pointer

    /// Hover, the chip's hit area and click-through, from wherever the pointer is.
    func pointerMoved() {
        guard let panel = panel else { return }
        let mouse = NSEvent.mouseLocation
        let p = PillLayout.pillPoint(screen: mouse, panelFrame: panel.frame, topInset: topInset)
        pointerInside = CGRect(x: 0, y: 0, width: pillWidth, height: PillLayout.height).contains(p)
        let inHit = showChip && phase.chipLive && hitRect.contains(p)
        // While the button is held, keep the clicks: its mouseUp must come back here.
        if !chipPressed && panel.ignoresMouseEvents == inHit { panel.ignoresMouseEvents = !inHit }
        setChipHover(inHit)
    }

    func setChipHover(_ hover: Bool) {
        guard hover != chipHover else { return }
        chipHover = hover
        if !chipPressed {
            chip = chip.retarget(hover ? chipFill.hover : chipFill.rest, at: now(), duration: PillMotion.chipHoverSeconds, curve: .linear)
        }
        view.needsDisplay = true
    }

    func mouseDown(at p: CGPoint) {
        guard showChip, phase.chipLive, hitRect.contains(p) else { return }
        chipPressed = true
        chip = PillTween(chipFill.pressed)  // pressed is instant
        view.needsDisplay = true
        if learned {
            // Let the pressed fill show before unlearning blocks for a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.unlearnWords() }
            return
        }
        if state == "recording", let flag = historyFlag {
            // Stop listening: xhisper.sh drops the recording, plays the cancel
            // sound and leaves this pill to finish its exit.
            FileManager.default.createFile(atPath: flag, contents: nil)
        }
        riseIntoHistory()
    }

    var historyFlag: String? { env["XHISPER_HISTORYFLAG"].flatMap { $0.isEmpty ? nil : $0 } }

    /// Open the History window and lift into it (A8), then quit.
    func riseIntoHistory() {
        launchHistory()
        let t = now()
        // From the sink: the rise does not sink, the pocket fades with the pill
        // from where it stands (the pending exit sees .launching and skips).
        if case .sinking = phase { pocket = PillTween(pocket.value(at: t)) }
        phase = .launching(pose(at: t))
        phaseStart = t
        DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.launchSeconds + 0.04) { Overlay.quit() }
    }

    /// The hotkey's double tap drops the History flag without a click: the
    /// recording pill answers it like a click on its chip.
    func checkHistoryFlag(at t: Double) {
        guard state == "recording", !isLeaving, t - lastFlagCheck >= 0.05, let flag = historyFlag else { return }
        lastFlagCheck = t
        if FileManager.default.fileExists(atPath: flag) { riseIntoHistory() }
    }

    func mouseUp() {
        guard chipPressed, !isLeaving else { return }
        chipPressed = false
        chip = chip.retarget(chipHover ? chipFill.hover : chipFill.rest, at: now(), duration: PillMotion.chipHoverSeconds, curve: .linear)
        pointerMoved()
        view.needsDisplay = true
    }

    func unlearnWords() {
        guard !unlearned else { return }  // a double click
        var ok = false
        let p = Process()
        p.executableURL = URL(fileURLWithPath: learnCommand())
        p.arguments = ["remove"] + unlearn
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            let deadline = Date().addingTimeInterval(5)
            while p.isRunning && Date() < deadline { usleep(20_000) }
            ok = !p.isRunning
        }
        notice = ok ? "Unlearned: " + unlearn.joined(separator: ", ") : "Could not unlearn"
        unlearned = true  // let it close even under the pointer
        showChip = false
        chipPressed = false
        setChipHover(false)
        panel?.ignoresMouseEvents = true
        view.needsDisplay = true
        scheduleClose(after: 1.4)
    }

    // MARK: Animation

    /// Where the window is and how opaque, for the current phase.
    func pose(at t: Double) -> PillMotion.Pose {
        let elapsed = t - phaseStart
        switch phase {
        case .shown, .sinking: return PillMotion.entry(elapsed, reduceMotion: reduceMotion)
        case .closing(let from): return PillMotion.exit(elapsed, from: from, reduceMotion: reduceMotion)
        case .launching(let from): return PillMotion.launch(elapsed, from: from, reduceMotion: reduceMotion)
        }
    }

    func sampleLevel() {
        let now = Date()
        guard now.timeIntervalSince(lastPush) >= levelPushSeconds else { return }
        lastPush = now
        guard let db = readTailDB(path: wavPath) else { return }
        live = true
        meter.push(db: db)
    }

    func tick(lookAtApp: Bool = true) {
        guard let panel = panel else { return }
        let t = now()
        if state == "recording" && !isLeaving { sampleLevel() }
        checkHistoryFlag(at: t)
        if lookAtApp { followApp(at: t) }
        let p = pose(at: t)
        let m = PillLayout.shadowMargin
        panel.setFrameOrigin(NSPoint(x: origin.x - m, y: origin.y - m - p.offset))
        panel.alphaValue = p.alpha
        // The pill moves under a still pointer while it slides in.
        if case .shown = phase, t - phaseStart < PillMotion.entrySeconds + 0.05 { pointerMoved() }
        view.needsDisplay = true
    }

    /// The bar height the state asks for right now.
    func targetHeight(_ i: Int, _ t: Double) -> CGFloat {
        switch state {
        case "recording":
            return live ? PillMotion.liveHeight(level: meter.levels[i], bar: i) : PillMotion.idleHeight(i, t - startTime)
        case "transcribing", "editing": return PillMotion.slowWave(i, t - startTime)
        default: return PillMotion.stillHeight(state, i) ?? PillLayout.minBar
        }
    }

    func barHeight(_ i: Int, _ t: Double) -> CGFloat {
        let target = targetHeight(i, t)
        guard let from = heightsFrom, heightsSeconds > 0 else { return target }
        let e = CGFloat(Curve.std((t - heightsStart) / heightsSeconds))
        return from[i] + (target - from[i]) * e
    }

    // MARK: Drawing

    private func capsule(_ rect: CGRect) -> CGPath {
        let r = min(rect.height / 2, rect.width / 2)
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    /// Fills `path` in one shadow, outside the path only (as CSS draws a
    /// box-shadow), so the pill's 7 % transparency does not show it.
    private func shadow(_ cg: CGContext, _ path: CGPath, alpha: CGFloat, blur: CGFloat, y: CGFloat) {
        cg.saveGState()
        cg.addRect(cg.boundingBoxOfClipPath)
        cg.addPath(path)
        cg.clip(using: .evenOdd)
        let s = NSShadow()
        s.shadowColor = NSColor(white: 0, alpha: alpha)
        s.shadowBlurRadius = blur
        s.shadowOffset = NSSize(width: 0, height: -y)  // shadows ignore the view's flip: negative is down
        s.set()
        cg.addPath(path)
        cg.setFillColor(.black)
        cg.fillPath()
        cg.restoreGState()
    }

    func draw(_ cg: CGContext) {
        let t = now()
        let w = pillWidth, h = PillLayout.height, cy = h / 2
        if iconOn { drawPocketBody(cg, t) } else {
            let body = capsule(CGRect(x: 0, y: 0, width: w, height: h))
            shadow(cg, body, alpha: 0.32, blur: 18, y: 6)  // ambient
            shadow(cg, body, alpha: 0.30, blur: 2, y: 1)   // contact
            cg.addPath(body)
            cg.setFillColor(surface.cgColor)
            cg.fillPath()
            // 1 pt inner edge: keeps the capsule readable over dark apps.
            cg.addPath(capsule(CGRect(x: 0.5, y: 0.5, width: w - 1, height: h - 1)))
            cg.setStrokeColor(edge.cgColor)
            cg.setLineWidth(1)
            cg.strokePath()
        }

        if learned { drawNotice(cg, cy: cy) } else {
            drawBars(cg, t, cy: cy)
            drawLabels(t, cy: cy)
            drawMessage(t, cy: cy)
        }

        if showChip {
            cg.addPath(capsule(chipRect))
            cg.setFillColor(CGColor(gray: 1, alpha: CGFloat(chip.value(at: t))))
            cg.fillPath()
            let attrs: [NSAttributedString.Key: Any] = [.font: chipFont, .foregroundColor: inkPrimary]
            let size = (chipLabel as NSString).size(withAttributes: attrs)
            (chipLabel as NSString).draw(at: NSPoint(x: chipRect.midX - size.width / 2, y: cy - size.height / 2), withAttributes: attrs)
        }
    }

    /// The capsule grown into the pocket (fill, both shadows, 1 pt inner edge),
    /// and the app's icon in it.
    private func drawPocketBody(_ cg: CGContext, _ t: Double) {
        let w = pillWidth, h = PillLayout.height
        let rise = CGFloat(pocket.value(at: t))
        let body = PillPocket.outline(rise: rise, width: w)
        shadow(cg, body, alpha: 0.32, blur: 18, y: 6)  // ambient
        shadow(cg, body, alpha: 0.30, blur: 2, y: 1)   // contact
        cg.addPath(body)
        cg.setFillColor(surface.cgColor)
        cg.fillPath()
        cg.setStrokeColor(edge.cgColor)
        if rise < PillLayout.pocketMinRise {
            cg.addPath(capsule(CGRect(x: 0.5, y: 0.5, width: w - 1, height: h - 1)))
            cg.setLineWidth(1)
            cg.strokePath()
        } else {
            // 2 wide, clipped to the outline: its inner half is the 1 pt edge.
            cg.saveGState()
            cg.addPath(body)
            cg.clip()
            cg.addPath(body)
            cg.setLineWidth(2)
            cg.strokePath()
            cg.restoreGState()
        }

        let alpha = PillPocket.iconAlpha(rise: rise)
        guard alpha > 0, let current = icon else { return }
        let swap = PillMotion.iconSwap(elapsed: max(0, t - swapStart), reduceMotion: reduceMotion)
        if !swap.old { oldIcon = nil }
        let image = swap.old ? (oldIcon ?? current) : current
        image.draw(in: PillPocket.iconRect(rise: rise, scale: swap.scale), from: .zero, operation: .sourceOver,
                   fraction: alpha, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    private func drawBars(_ cg: CGContext, _ t: Double, cy: CGFloat) {
        let alpha = CGFloat(barAlpha.value(at: t))
        let progress = barsTween.value(at: t), palette = paletteMix.value(at: t), coral = coralMix.value(at: t)
        for i in 0..<PillLayout.barCount {
            let c = IconPalette.barColor(from: barsFrom[i], to: barsTo[i], progress: progress, paletteMix: palette, coralMix: coral)
            cg.setFillColor(CGColor(srgbRed: CGFloat(c.r / 255), green: CGFloat(c.g / 255), blue: CGFloat(c.b / 255), alpha: alpha))
            let bh = barHeight(i, t)
            let rect = CGRect(x: PillLayout.barX(i), y: cy - bh / 2, width: PillLayout.barWidth, height: bh)
            let r = min(PillLayout.barRadius, bh / 2)
            cg.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
            cg.fillPath()
        }
    }

    /// The label, crossfading with a 4 pt lift when it changes (none under
    /// Reduce Motion).
    private func drawLabels(_ t: Double, cy: CGFloat) {
        var p: CGFloat = 1
        if let old = oldLabel {
            p = CGFloat(Curve.std((t - labelStart) / PillMotion.labelSeconds))
            if p >= 1 { oldLabel = nil } else {
                drawLabel(old, t, cy: cy, dy: reduceMotion ? 0 : -PillMotion.labelLift * p, fade: 1 - p)
            }
        }
        drawLabel(label, t, cy: cy, dy: reduceMotion ? 0 : PillMotion.labelLift * (1 - p), fade: p)
    }

    private func drawLabel(_ l: PillLabel, _ t: Double, cy: CGFloat, dy: CGFloat, fade: CGFloat) {
        guard fade > 0 else { return }
        func attrs(_ a: CGFloat) -> [NSAttributedString.Key: Any] {
            [.font: labelFont, .foregroundColor: srgb(inkLabel.r, inkLabel.g, inkLabel.b, l.alpha * fade * a)]
        }
        let size = (l.text as NSString).size(withAttributes: attrs(1))
        let y = cy - size.height / 2 + dy
        (l.text as NSString).draw(at: NSPoint(x: PillLayout.labelX, y: y), withAttributes: attrs(1))
        guard l.dots else { return }
        // Three dots always laid out, pulsing in opacity: no text ever grows.
        for k in 0..<3 {
            let x = PillLayout.labelX + size.width + CGFloat(k) * PillLayout.dotWidth
            ("." as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs(PillMotion.dotAlpha(k, t - startTime)))
        }
    }

    /// Copied: the check at the 16 pt padding and the message after it, in the
    /// label's font and ink, rising 4 pt as they fade in (none under Reduce
    /// Motion); the text is cut with an ellipsis before the chip.
    private func drawMessage(_ t: Double, cy: CGFloat) {
        let fade = CGFloat(message.value(at: t))
        guard fade > 0 else { return }
        let dy = reduceMotion ? 0 : PillMotion.labelLift * (1 - fade)
        let checkW = checkImage.map { $0.size.width } ?? 0
        if let check = checkImage {
            let r = NSRect(x: PillLayout.padLeft, y: (cy - check.size.height / 2).rounded() + dy,
                           width: check.size.width, height: check.size.height)
            check.draw(in: r, from: .zero, operation: .sourceOver, fraction: fade, respectFlipped: true, hints: nil)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: labelFont, .paragraphStyle: style,
            .foregroundColor: srgb(inkLabel.r, inkLabel.g, inkLabel.b, PillLayout.labelAlpha("copied") * fade)]
        let text = (stateLabels["copied"] ?? "Copied") as NSString
        let height = text.size(withAttributes: attrs).height
        let slot = PillLayout.copiedTextWidth(pillWidth: pillWidth, chip: showChip ? chipRect : nil, check: checkW)
        text.draw(in: NSRect(x: PillLayout.copiedTextX(check: checkW), y: cy - height / 2 + dy, width: slot, height: height),
                  withAttributes: attrs)
    }

    /// "Learned" regular + the words semibold (", " between them).
    static func noticeText(_ notice: String) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: learnedFont, .foregroundColor: srgb(inkLabel.r, inkLabel.g, inkLabel.b, 0.9)]
        let bold: [NSAttributedString.Key: Any] = [.font: learnedWordFont, .foregroundColor: inkPrimary]
        let (prefix, words) = splitNotice(notice)
        let s = NSMutableAttributedString(string: words.isEmpty ? prefix : prefix + " ", attributes: plain)
        for (i, word) in words.enumerated() {
            if i > 0 { s.append(NSAttributedString(string: ", ", attributes: plain)) }
            s.append(NSAttributedString(string: word, attributes: bold))
        }
        return s
    }

    private func drawNotice(_ cg: CGContext, cy: CGFloat) {
        var x = PillLayout.learnedPadLeft
        if !unlearned, let check = checkImage {
            let r = NSRect(x: x, y: (cy - check.size.height / 2).rounded(), width: check.size.width, height: check.size.height)
            check.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += check.size.width + PillLayout.learnedGap
        }
        let text = Pill.noticeText(notice)
        text.draw(at: NSPoint(x: x, y: cy - text.size().height / 2))
    }
}

/// The learned pill's check: SF Symbol checkmark, 12 bold, in the success green.
private let checkImage: NSImage? = {
    guard let symbol = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .bold)) else { return nil }
    return NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        success.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}()

enum Overlay {
    static let pidFile = Runtime.path("xhisper-notify.pid")
    static var pill: Pill?
    static var termSource: DispatchSourceSignal?
    static var nextSource: DispatchSourceSignal?
    static let nextStateFile = Runtime.path("xhisper-notify.next")
    static let ackFile = Runtime.path("xhisper-notify.ack")

    static func main(_ args: [String]) -> Int32 {
        guard let state = args.first else {
            FileHandle.standardError.write(Data("usage: Xhisper notify <state> [--timeout MS] [--label TEXT] [--unlearn WORD,...] [--snapshot FILE [--app BUNDLE_ID]]\nstates: recording, transcribing, editing, done, silent, error, cancelled, copied, learned, hide\n".utf8))
            return 1
        }
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let timeout = value("--timeout").flatMap { Int($0) } ?? 0
        let unlearn = (value("--unlearn") ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }

        // A check, not a pill: no hand-off, no kill, no pid file, no window.
        if let file = value("--snapshot") {
            return snapshot(state: state, label: value("--label"), unlearn: unlearn, app: value("--app"), to: file)
        }

        // A later stage of a dictation goes to the pill already on screen (see
        // `inPlaceStates`). It is handed over in a file, then SIGUSR1; the pill
        // installs its handler before it registers its pid, so any pid found here
        // is one that will not die of the signal. Only an older pill qualifies: a
        // slow `done` from the last dictation must not close the next one's pill.
        if inPlaceStates.contains(state) {
            let me = getpid()
            if let pid = readPid(pidFile), pid != me, isAlive(pid), isOverlay(processArgs(pid)),
               isOlder(pid, startTime(me), me) {
                let acked = PillHandoff.ackedStates.contains(state)
                if acked { unlink(ackFile) }
                try? PillHandoff.encode(state: state, timeoutMs: timeout).write(toFile: nextStateFile, atomically: true, encoding: .utf8)
                kill(pid, SIGUSR1)
                // A final state must be seen: if that pill cannot take it (a
                // Learned notice, one on its way out), show our own below.
                if !acked || waitForAck(state) { return 0 }
            }
            // Nothing on screen to update: a lone "done" shows nothing (no checkmark).
            if state == "done" { killExisting(); return 0 }
        }

        killExisting()
        if state == "hide" { return 0 }

        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { quit() }
        source.resume()
        termSource = source

        signal(SIGUSR1, SIG_IGN)
        let next = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        // Runs once app.run() drains the main queue, so the pill exists by then.
        next.setEventHandler {
            // Claim the file before reading it: a read-then-unlink could delete
            // a later state (a `done`) written in between, and leave the pill up.
            let mine = nextStateFile + ".\(getpid())"
            guard rename(nextStateFile, mine) == 0 else { return }
            defer { unlink(mine) }
            guard let s = try? String(contentsOfFile: mine, encoding: .utf8),
                  let handoff = PillHandoff.decode(s) else { return }
            apply(handoff)
        }
        next.resume()
        nextSource = next

        // Register before building the window, so the next overlay can find us.
        writePid(pidFile)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let p = Pill(state: state, label: value("--label"), unlearn: unlearn)
        pill = p
        p.show(timeoutMs: timeout)
        app.run()
        return 0
    }

    /// `notify STATE --snapshot FILE [--app BUNDLE_ID]`: that pill drawn once
    /// into a PNG at 2x, pocket fully up when the app has an icon. 1 when the
    /// file cannot be written.
    static func snapshot(state: String, label: String?, unlearn: [String], app: String?, to file: String) -> Int32 {
        let p = Pill(state: state, label: label, unlearn: unlearn)
        let t = now()
        if let id = app ?? AppIcon.frontmost(excluding: Pill.ownBundleID)?.bundleID {
            p.setApp(id, at: t, animated: false)
        }
        let size = p.view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
        rep.size = size  // 2 pixels a point: AppKit draws it like a Retina window (shadows in points too)
        p.view.cacheDisplay(in: p.view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: file))) != nil else {
            FileHandle.standardError.write(Data("cannot write \(file)\n".utf8))
            return 1
        }
        return 0
    }

    static func apply(_ h: (state: String, timeoutMs: Int)) {
        let ok = pill?.update(to: h.state, timeoutMs: h.timeoutMs) ?? false
        if PillHandoff.ackedStates.contains(h.state) {
            try? PillHandoff.ack(state: h.state, accepted: ok).write(toFile: ackFile, atomically: true, encoding: .utf8)
        }
    }

    /// The pill's answer to a final state, false when it refused or is wedged.
    static func waitForAck(_ state: String) -> Bool {
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            if let s = try? String(contentsOfFile: ackFile, encoding: .utf8),
               let ok = PillHandoff.accepted(s, for: state) {
                unlink(ackFile)
                return ok
            }
            usleep(10_000)
        }
        return false
    }

    /// Drop our registration only if it is still ours: an unconditional unlink
    /// let a slow-exiting overlay delete its successor's registration.
    static func quit() -> Never {
        pill?.teardown()
        if readPid(pidFile) == getpid() { unlink(pidFile) }
        exit(0)
    }

    /// argv of this program running as an overlay, not something naming it.
    static func isOverlay(_ argv: [String]) -> Bool {
        argv.count > 1 && (argv[0] as NSString).lastPathComponent == "Xhisper" && argv[1] == "notify"
    }

    /// Overlays only ever supersede their predecessors: killing a newer one
    /// would take down the pill meant to replace ours.
    static func isOlder(_ pid: pid_t, _ myStart: Double?, _ me: pid_t) -> Bool {
        guard let other = startTime(pid), let mine = myStart else { return pid < me }
        return other != mine ? other < mine : pid < me
    }

    static func killExisting() {
        let me = getpid()
        let myStart = startTime(me)
        var targets = Set(userProcessIDs().filter { $0 != me && isOverlay(processArgs($0)) && isOlder($0, myStart, me) })
        if let recorded = readPid(pidFile), recorded != me, isOverlay(processArgs(recorded)), isOlder(recorded, myStart, me) {
            targets.insert(recorded)
        }
        targets.forEach { kill($0, SIGTERM) }
        let deadline = Date().addingTimeInterval(0.5)
        while !targets.isEmpty && Date() < deadline {
            targets = targets.filter { isAlive($0) && isOverlay(processArgs($0)) }
            if !targets.isEmpty { usleep(20_000) }
        }
        targets.forEach { kill($0, SIGKILL) }
        if let recorded = readPid(pidFile), !isAlive(recorded) { unlink(pidFile) }
    }
}
