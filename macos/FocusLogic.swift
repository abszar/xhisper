import Foundation

// Pure logic of the focus probe (`Xhisper focus`, AX.swift): does the focused
// element take text? field / nofield / unknown. `nofield` only when the focus
// is positively known to take no text; every doubt is `unknown`, which pastes
// as before (clipboard fallback, spec 2026-12-11). takesText is also the
// History window's Paste rule (AXCommand.hasFocusedTextField).
// Foundation only: compiled into the selftest (make check).

enum FocusVerdict: String { case field, nofield, unknown }

/// An element was read / the app answered "no focused element" / error or timeout.
enum FocusRead { case element, none, failed }

struct FocusFacts: Equatable {
    var trusted = true            // AXIsProcessTrusted()
    var read = FocusRead.element
    var hasWindow = true          // only read when read == .none: the app has a focused or main window
    var bundleID = ""             // the element's app, else the frontmost app
    var role = ""
    var editableAncestor = false  // AXEditableAncestor present (not read when an earlier fact decides)
    var stringValue = false       // AXValue is a String (not read when an earlier fact decides)
    var settable = false          // AXValue is settable (not read when an earlier fact decides)
    var childCount = 0            // only read for AXWebArea
}

enum FocusLogic {
    static let capSeconds = 0.3            // the whole probe
    static let axTimeout: Float = 0.25     // each AX call

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Controls whose value is a number or a choice: settable, but take no typing.
    static let nonTextRoles: Set<String> = ["AXSlider", "AXIncrementor", "AXCheckBox", "AXRadioButton",
                                            "AXPopUpButton", "AXDisclosureTriangle", "AXScrollBar"]
    /// Roles that only have the focus when a real non-text control does.
    static let inertRoles: Set<String> = nonTextRoles.union([
        "AXButton", "AXMenuButton", "AXColorWell", "AXLink", "AXImage", "AXList", "AXOutline",
        "AXTable", "AXBrowser", "AXRow", "AXTabGroup", "AXToolbar", "AXMenu", "AXMenuBar", "AXMenuItem", "AXMenuBarItem",
    ])
    /// Fully native apps: whatever has the focus there, accessibility sees it.
    static let nativeApps: Set<String> = ["com.apple.finder"]

    /// Raw AXError values that are an answer: success, attributeUnsupported,
    /// noValue ("there is none"). Anything else (cannotComplete = timeout,
    /// failure, apiDisabled, ...) is doubt: the probe's read failed, never a no.
    static let answeredAXErrors: Set<Int32> = [0, -25205, -25212]

    static func answered(_ rawAXError: Int32) -> Bool { answeredAXErrors.contains(rawAXError) }

    /// A text role, an editable ancestor (web contenteditable), or a settable
    /// text value outside slider-like roles (custom editors).
    static func takesText(role: String, editableAncestor: Bool, stringValue: Bool, settable: Bool) -> Bool {
        textRoles.contains(role) || editableAncestor || (!nonTextRoles.contains(role) && stringValue && settable)
    }

    /// The spec's eight rules, first match wins.
    static func verdict(_ f: FocusFacts) -> FocusVerdict {
        if !f.trusted { return .unknown }
        if f.read == .failed { return .unknown }
        if f.read == .element,
           takesText(role: f.role, editableAncestor: f.editableAncestor, stringValue: f.stringValue, settable: f.settable) {
            return .field
        }
        if nativeApps.contains(f.bundleID) { return .nofield }
        if f.read == .none { return f.hasWindow ? .unknown : .nofield }
        if f.role == "AXWebArea" { return f.childCount > 0 ? .nofield : .unknown }
        if inertRoles.contains(f.role) { return .nofield }
        return .unknown
    }

    /// `VERDICT ROLE BUNDLE_ID`: always three words, "-" for none.
    static func line(_ v: FocusVerdict, role: String, bundleID: String) -> String {
        func word(_ s: String) -> String {
            s.isEmpty ? "-" : String(s.map { $0.isWhitespace ? "_" : $0 })
        }
        return "\(v.rawValue) \(word(role)) \(word(bundleID))"
    }
}
