import Foundation

// Pure logic of the menu bar button (MenuBar.swift), port of xhisper-tray's.
// Foundation only: compiled into the selftest (make check).

enum MenuBarState: String {
    case idle, recording, working
}

/// recording = a live run whose WAV grew in the last 0.6 s (rec appends to it
/// continuously); working = a live run past that (transcribing, pasting).
func menuBarState(pipelineLive: Bool, wavAge: Double?) -> MenuBarState {
    guard pipelineLive else { return .idle }
    if let age = wavAge, age < 0.6 { return .recording }
    return .working
}

/// xhisper.pid ("PID EPOCH") names a live xhisper run: the process exists, its
/// argv mentions xhisper (a recycled pid does not), and it is not older than
/// 1800 s (a wedged run; xhisper.sh kills those itself).
func xhisperRunLive(pidText: String?, now: Double, alive: (pid_t) -> Bool, args: (pid_t) -> [String]) -> Bool {
    guard let parts = pidText?.split(whereSeparator: { $0 == " " || $0 == "\n" }),
          let first = parts.first, let pid = pid_t(first), pid > 0, alive(pid) else { return false }
    guard args(pid).contains(where: { $0.contains("xhisper") }) else { return false }
    if parts.count > 1, let started = Double(parts[1]), now - started > 1800 { return false }
    return true
}

enum MenuBarClick {
    case plain    // left click
    case send     // Option-click or middle click
    case menu     // right click or Control-click
}

enum MenuBarAction: Equatable {
    case toggle, send, showMenu
}

/// What a click does. A click that starts a dictation is always a plain
/// toggle; one that stops a live run sends (Return after the paste) when it
/// was a send click, or when "Send with Enter every time" is ticked.
func menuBarAction(_ click: MenuBarClick, live: Bool, sendAlways: Bool) -> MenuBarAction {
    switch click {
    case .menu: return .showMenu
    case .send: return live ? .send : .toggle
    case .plain: return live && sendAlways ? .send : .toggle
    }
}

/// The right-click menu, top to bottom ("-" is a separator). Stats sits
/// under History.
func menuBarMenuTitles(live: Bool) -> [String] {
    [live ? "Stop dictation" : "Start dictation", "Stop and send (Return)", "Send with Enter every time",
     "-", "History", "Stats", "-", "Quit menu bar button"]
}

/// A second click within 0.35 s is part of the first: one action, never a
/// start followed at once by a stop.
struct ClickGuard {
    var last = -Double.infinity
    let interval = 0.35
    mutating func accept(at time: Double) -> Bool {
        guard time - last >= interval else { return false }
        last = time
        return true
    }
}

/// $XDG_STATE_HOME/xhisper/tray.json, {"send_always": true}: the same file and
/// key as xhisper-tray on Linux.
enum TraySettings {
    static func path(_ env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let state = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.local/state")
        return state + "/xhisper/tray.json"
    }

    static func load(_ file: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func sendAlways(_ file: String) -> Bool { (load(file)["send_always"] as? Bool) ?? false }

    /// Keeps any other key in the file; temp file + rename, 0600 under 0700.
    @discardableResult
    static func setSendAlways(_ on: Bool, _ file: String) -> Bool {
        var settings = load(file)
        settings["send_always"] = on
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys]) else { return false }
        let tmp = file + ".tmp"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        return rename(tmp, file) == 0
    }
}
