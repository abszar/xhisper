import AppKit

// `Xhisper menubar`: the xhisper mark in the menu bar, port of xhisper-tray.
// Click: `xhisper --toggle` (start, then stop and paste). Option-click or a
// middle click on a live run: `xhisper --send` (Return after the paste).
// Right click or Control-click: the menu (Start/Stop, Stop and send, the
// "Send with Enter every time" checkbox, History, Quit). The decisions are in
// MenuBarLogic.swift (selftested). Started at login by the LaunchAgent
// io.github.abszar.xhisper.menubar; one instance per user (flock). Quit exits
// 0, which the agent does not restart (KeepAlive only on failure).
//
// A status item click does not activate this accessory app, so the user's app
// stays frontmost and xhisper pastes into it. Linux needed to give the focus
// back after a top bar click (GNOME Shell took it); macOS does not.
// Its own process, not the hotkey agent's: a problem here never costs the
// hotkey, and it needs no Accessibility or Input Monitoring.
enum MenuBar {
    static var controller: MenuBarController?

    static func log(_ message: String) { appendLine(Runtime.path("xhisper-menubar.log"), message) }

    static func main(_ args: [String]) -> Int32 {
        let lock = open(Runtime.path("xhisper-menubar.lock"), O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            log("already running")
            return 0
        }
        signal(SIGCHLD, SIG_IGN)  // launched dictations are fire-and-forget
        var command = "/usr/local/bin/xhisper"
        if let cmd = ProcessInfo.processInfo.environment["XHISPER_CMD"], !cmd.isEmpty { command = cmd }
        log("starting (command: \(command))")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        controller = MenuBarController(command: command)
        app.run()
        return 0
    }
}

final class MenuBarController: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let command: String
    let settingsFile = TraySettings.path()
    var state: MenuBarState?
    var clickGuard = ClickGuard()
    var sendAlways: Bool

    static let coral = NSColor(srgbRed: 232 / 255, green: 115 / 255, blue: 102 / 255, alpha: 1)
    static let mark: [CGFloat] = [5, 9, 14, 8, 11]  // the History window's header mark, 14 high

    init(command: String) {
        self.command = command
        sendAlways = TraySettings.sendAlways(settingsFile)
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp, .otherMouseUp])
        }
        // The button's action never fires for a middle click (2026-10-19: only
        // left and right clicks reached clicked(_:)), so catch it here.
        NSEvent.addLocalMonitorForEvents(matching: [.otherMouseUp]) { [weak self] event in
            guard let self = self, let window = self.item.button?.window, event.window === window else { return event }
            self.log("event: middle click (button \(event.buttonNumber))")
            self.handle(.send)
            return nil
        }
        refresh()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)  // keeps polling while the menu is open
    }

    // MARK: state

    func pipelineLive() -> Bool {
        let text = try? String(contentsOfFile: Runtime.path("xhisper.pid"), encoding: .utf8)
        return xhisperRunLive(pidText: text, now: Date().timeIntervalSince1970, alive: isAlive, args: processArgs)
    }

    func wavAge() -> Double? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: Runtime.path("xhisper.wav")),
              let modified = attrs[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(modified)
    }

    func refresh() {
        let now = menuBarState(pipelineLive: pipelineLive(), wavAge: wavAge())
        guard now != state else { return }
        state = now
        item.button?.image = MenuBarController.icon(now)
        updateTooltip()
    }

    func updateTooltip() {
        switch state ?? .idle {
        case .idle: item.button?.toolTip = "xhisper: click to dictate"
        case .recording: item.button?.toolTip = sendAlways
            ? "xhisper: recording, click to stop and send"
            : "xhisper: recording, click to stop (Option-click: stop and send)"
        case .working: item.button?.toolTip = "xhisper: transcribing"
        }
    }

    /// The five-bar mark. Idle and working are template images, so the menu bar
    /// tints them for its own appearance (the Linux ink would vanish on a light
    /// menu bar); working at 55 %. Recording is not a template: coral stays coral.
    static func icon(_ state: MenuBarState) -> NSImage {
        let width: CGFloat = 2, gap: CGFloat = 1.5
        let total = CGFloat(mark.count) * width + CGFloat(mark.count - 1) * gap
        let size = NSSize(width: total + 4, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let color: NSColor = state == .recording ? coral : NSColor.black.withAlphaComponent(state == .working ? 0.55 : 1)
            color.setFill()
            var x = (rect.width - total) / 2
            for h in mark {
                NSBezierPath(roundedRect: NSRect(x: x, y: (rect.height - h) / 2, width: width, height: h),
                             xRadius: width / 2, yRadius: width / 2).fill()
                x += width + gap
            }
            return true
        }
        image.isTemplate = state != .recording
        image.accessibilityDescription = "xhisper"
        return image
    }

    // MARK: clicks

    @objc func clicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else { return }
        let click: MenuBarClick
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            click = .menu
        } else if event.type == .otherMouseUp || event.modifierFlags.contains(.option) {
            click = .send
        } else {
            click = .plain
        }
        handle(click)
    }

    func handle(_ click: MenuBarClick) {
        let action = menuBarAction(click, live: pipelineLive(), sendAlways: sendAlways)
        if action == .showMenu { return showMenu() }
        guard clickGuard.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
        run(action == .send ? "--send" : "--toggle")
    }

    func run(_ flag: String) {
        log("click: \(command) \(flag) (frontmost: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"))")
        spawnDetached([command, flag])
        // Show the change at once; the poll confirms it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.refresh() }
    }

    func log(_ message: String) { MenuBar.log(message) }

    // MARK: menu

    func showMenu() {
        let live = pipelineLive()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let toggle = NSMenuItem(title: live ? "Stop dictation" : "Start dictation", action: #selector(menuToggle), keyEquivalent: "")
        let send = NSMenuItem(title: "Stop and send (Return)", action: #selector(menuSend), keyEquivalent: "")
        send.isEnabled = live
        let always = NSMenuItem(title: "Send with Enter every time", action: #selector(menuSendAlways), keyEquivalent: "")
        always.state = sendAlways ? .on : .off
        let history = NSMenuItem(title: "History", action: #selector(menuHistory), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit menu bar button", action: #selector(menuQuit), keyEquivalent: "")
        for entry in [toggle, send, always, .separator(), history, .separator(), quit] {
            entry.target = self
            menu.addItem(entry)
        }
        // Attached only while it is shown, so a plain click keeps reaching clicked(_:).
        item.menu = menu
        item.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) { item.menu = nil }

    @objc func menuToggle() {
        // Same rule as a click on the icon (the checkbox turns a stop into a send).
        let action = menuBarAction(.plain, live: pipelineLive(), sendAlways: sendAlways)
        run(action == .send ? "--send" : "--toggle")
    }

    @objc func menuSend() {
        if pipelineLive() { run("--send") }
    }

    @objc func menuSendAlways() {
        sendAlways.toggle()
        if !TraySettings.setSendAlways(sendAlways, settingsFile) { log("cannot save \(settingsFile)") }
        log("send with Enter every time: \(sendAlways ? "on" : "off")")
        updateTooltip()
    }

    @objc func menuHistory() { launchHistory() }

    @objc func menuQuit() {
        log("quit from the menu")
        NSApp.terminate(nil)
    }
}
