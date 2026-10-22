import CoreGraphics
import ApplicationServices
import Foundation

// Cmd+V into the focused app, like xhispertool's uinput Ctrl+V on Linux: the
// virtual key is the V position (kVK_ANSI_V), stable on QWERTY, AZERTY and
// QWERTZ, and the text itself travels through the clipboard.
enum Paste {
    static func main(_ args: [String]) -> Int32 { keystroke(shift: args.contains("--shift")) }

    /// 0 sent, 2 no Accessibility, 1 no event source.
    static func keystroke(shift: Bool = false) -> Int32 {
        var flags: CGEventFlags = .maskCommand
        if shift { flags.insert(.maskShift) }
        return post(9, flags: flags)  // kVK_ANSI_V
    }

    /// `Xhisper key return`: Return after a paste (`xhisper --send`). Virtual
    /// key 36 (kVK_Return) is the same on every layout. Same exit codes.
    static func key(_ args: [String]) -> Int32 {
        guard args.first == "return" else {
            FileHandle.standardError.write(Data("usage: Xhisper key return\n".utf8))
            return 64
        }
        return post(36, flags: [])
    }

    static func post(_ v: CGKeyCode, flags: CGEventFlags) -> Int32 {
        // Without Accessibility macOS drops posted events silently: say so.
        guard AXIsProcessTrusted() else { return 2 }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return 1 }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false) else { return 1 }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(10_000)
        up.post(tap: .cghidEventTap)
        usleep(10_000)
        return 0
    }
}
