import AppKit
import ApplicationServices

// Accessibility reads: the frontmost app (tone and terminal detection) and,
// for xhisper-learn, the focused text field. Field text goes to stdout only,
// never to argv or a log.
enum AXCommand {
    static func copy(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success ? value : nil
    }

    static func element(_ v: CFTypeRef?) -> AXUIElement? {
        guard let v = v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    /// bundleId<TAB>appName<TAB>windowTitle. Bundle id plays the role of the
    /// X11 window class; the title needs Accessibility and is empty without it.
    static func front() -> Int32 {
        let app = NSWorkspace.shared.frontmostApplication
        var title = ""
        if let app = app {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElement, 0.5)
            if let window = element(copy(appElement, kAXFocusedWindowAttribute)) {
                title = (copy(window, kAXTitleAttribute) as? String) ?? ""
            }
        }
        func clean(_ s: String?) -> String {
            (s ?? "").replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        print("\(clean(app?.bundleIdentifier))\t\(clean(app?.localizedName))\t\(clean(title))")
        return 0
    }

    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1.0)  // also the default for every element
        if let el = element(copy(system, kAXFocusedUIElementAttribute)) { return el }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return element(copy(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute))
    }

    /// Whether the app's focused element takes typed text (the History
    /// window's Paste button shows only then). The rule is
    /// FocusLogic.takesText; facts that cannot change its answer are not read.
    static func hasFocusedTextField(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let el = element(copy(app, kAXFocusedUIElementAttribute)) else { return false }
        let role = (copy(el, kAXRoleAttribute) as? String) ?? ""
        let t = textFacts(el, role: role)  // t.doubt ignored: History keeps today's rule
        return FocusLogic.takesText(role: role, editableAncestor: t.editable, stringValue: t.string, settable: t.settable)
    }

    /// takesText's three element facts, read lazily: a text role needs none,
    /// an editable ancestor ends it, the value (possibly a long text) is read
    /// only when it can still decide. What is skipped cannot change the answer.
    /// `doubt`: a read that failed or timed out (FocusLogic.answered); the
    /// probe turns it into unknown, History's Paste ignores it as before.
    static func textFacts(_ el: AXUIElement, role: String) -> (editable: Bool, string: Bool, settable: Bool, doubt: Bool) {
        if FocusLogic.textRoles.contains(role) { return (false, false, false, false) }
        let (ancestorErr, ancestor) = read(el, "AXEditableAncestor")
        if ancestor != nil { return (true, false, false, false) }  // web contenteditable
        var doubt = !FocusLogic.answered(ancestorErr.rawValue)
        if FocusLogic.nonTextRoles.contains(role) { return (false, false, false, doubt) }
        let (valueErr, value) = read(el, kAXValueAttribute)
        doubt = doubt || !FocusLogic.answered(valueErr.rawValue)
        guard value is String else { return (false, false, false, doubt) }
        var settable: DarwinBoolean = false
        let settableErr = AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable)
        doubt = doubt || !FocusLogic.answered(settableErr.rawValue)
        return (false, true, settableErr == .success && settable.boolValue, doubt)
    }

    /// Give the keys back to `pid`'s window. A non-activating panel takes the
    /// keyboard without deactivating the user's app; once the panel is gone
    /// the window server leaves the keys with us until that app's window is
    /// made key again. Returns the AX results, for the log.
    @discardableResult
    static func refocus(_ pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = element(copy(app, kAXFocusedWindowAttribute)) ?? element(copy(app, kAXMainWindowAttribute))
        else { return "no window" }
        let main = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raise = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return "main \(main.rawValue), raise \(raise.rawValue)"
    }

    /// role, text and caret (in code points, like Python indices); nil once
    /// the element is gone.
    static func snapshot(_ el: AXUIElement) -> [String: Any]? {
        guard let role = copy(el, kAXRoleAttribute) as? String else { return nil }
        guard let text = copy(el, kAXValueAttribute) as? String else { return ["role": role] }
        var caret = -1
        if let r = copy(el, kAXSelectedTextRangeAttribute), CFGetTypeID(r) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(r as! AXValue, .cfRange, &range) {
                let utf16 = webCaretOnEmptyLastLine(range.location, selection: range.length,
                                                    utf16: Array(text.utf16), isWeb: isWebContent(el))
                caret = scalarOffset(text, utf16: utf16)
            }
        }
        return ["role": role, "text": text, "caret": caret]
    }

    /// A field inside a web page (Chrome, Electron): it exposes DOM attributes.
    static func isWebContent(_ el: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(el, &names) == .success, let list = names as? [String] else { return false }
        return list.contains("AXDOMClassList") || list.contains("AXDOMIdentifier")
    }

    static func emit(_ object: [String: Any]) {
        var object = object
        // Tell xhisper-learn why nothing was readable (it logs a permission hint).
        if !AXIsProcessTrusted() { object["denied"] = true }
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }

    /// `ax`: one JSON line. `ax --follow`: pin the element, one line per stdin line.
    static func main(_ args: [String]) -> Int32 {
        let el = focusedElement()
        if args.contains("--follow") {
            while readLine() != nil { emit(el.flatMap(snapshot) ?? ["gone": true]) }
        } else {
            emit(el.flatMap(snapshot) ?? [:])
        }
        return 0
    }
}

// `Xhisper focus`: does a text field have the focus? One line on stdout,
// `VERDICT ROLE BUNDLE_ID` (FocusLogic.line), never any field text or window
// title. Capped at FocusLogic.capSeconds: a watchdog answers `unknown - -`.
extension AXCommand {
    /// The raw AXError beside the value: `.noValue` ("no focused element")
    /// and a failed read lead to different verdicts.
    static func read(_ el: AXUIElement, _ attr: String) -> (AXError, CFTypeRef?) {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, attr as CFString, &value)
        return (err, err == .success ? value : nil)
    }

    static func capped(_ el: AXUIElement) -> AXUIElement {
        AXUIElementSetMessagingTimeout(el, FocusLogic.axTimeout)
        return el
    }

    static func focusFacts() -> FocusFacts {
        guard AXIsProcessTrusted() else { return FocusFacts(trusted: false) }
        var (err, value) = read(capped(AXUIElementCreateSystemWide()), kAXFocusedUIElementAttribute)
        // A system-wide read that errors (a timeout) is doubt: never fall back
        // on the frontmost app, whose answer could be a no.
        guard FocusLogic.answered(err.rawValue) else { return FocusFacts(read: .failed) }
        if element(value) == nil {
            // Nothing system-wide (no Spotlight-like panel): ask the frontmost app.
            guard let app = NSWorkspace.shared.frontmostApplication else { return FocusFacts(read: .failed) }
            let bundleID = app.bundleIdentifier ?? ""
            let appElement = capped(AXUIElementCreateApplication(app.processIdentifier))
            (err, value) = read(appElement, kAXFocusedUIElementAttribute)
            if err == .noValue {
                // A window read that failed is doubt: unknown, never "no window".
                let (focusedErr, focused) = read(appElement, kAXFocusedWindowAttribute)
                if element(focused) != nil { return FocusFacts(read: .none, hasWindow: true, bundleID: bundleID) }
                let (mainErr, main) = read(appElement, kAXMainWindowAttribute)
                if element(main) != nil { return FocusFacts(read: .none, hasWindow: true, bundleID: bundleID) }
                guard FocusLogic.answered(focusedErr.rawValue), FocusLogic.answered(mainErr.rawValue)
                else { return FocusFacts(read: .failed, bundleID: bundleID) }
                return FocusFacts(read: .none, hasWindow: false, bundleID: bundleID)
            }
            guard err == .success, element(value) != nil else { return FocusFacts(read: .failed, bundleID: bundleID) }
        }
        guard let el = element(value).map(capped) else { return FocusFacts(read: .failed) }
        var facts = FocusFacts()
        var pid: pid_t = 0
        // No pid, no app: empty, never the frontmost app's (it could be Finder).
        if AXUIElementGetPid(el, &pid) == .success {
            facts.bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        }
        let (roleErr, role) = read(el, kAXRoleAttribute)
        // A role that times out or an element already gone is a failed read;
        // an element with no role is merely odd (unknown by the rules).
        if !FocusLogic.answered(roleErr.rawValue) {
            facts.read = .failed
            return facts
        }
        facts.role = (role as? String) ?? ""
        let t = textFacts(el, role: facts.role)
        (facts.editableAncestor, facts.stringValue, facts.settable) = (t.editable, t.string, t.settable)
        // A fact that failed to read could have said "field": every doubt is unknown.
        if t.doubt {
            facts.read = .failed
            return facts
        }
        if facts.role == "AXWebArea" {
            var count: CFIndex = 0
            let countErr = AXUIElementGetAttributeValueCount(el, kAXChildrenAttribute as CFString, &count)
            if countErr == .success { facts.childCount = count }
            else if !FocusLogic.answered(countErr.rawValue) { facts.read = .failed }
        }
        return facts
    }

    /// `focus [--stall SECONDS]` (--stall: sleep before reading, to test the cap).
    static func focus(_ args: [String]) -> Int32 {
        let once = OneLine()
        DispatchQueue.global().asyncAfter(deadline: .now() + FocusLogic.capSeconds) {
            if once.write(FocusLogic.line(.unknown, role: "", bundleID: "")) { exit(0) }
        }
        if let i = args.firstIndex(of: "--stall"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            Thread.sleep(forTimeInterval: seconds)
        }
        let facts = focusFacts()
        once.write(FocusLogic.line(FocusLogic.verdict(facts), role: facts.role, bundleID: facts.bundleID))
        return 0
    }
}

/// The watchdog and the normal answer race: whichever comes first writes the
/// only line.
final class OneLine {
    private let lock = NSLock()
    private var written = false

    @discardableResult
    func write(_ line: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if written { return false }
        written = true
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
        return true
    }
}
