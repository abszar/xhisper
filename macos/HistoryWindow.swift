import AppKit

// History window chrome: the panel, root view, header and footer.

final class HistoryWindow: NSPanel {
    var onEscape: (() -> Void)?
    var onClose: (() -> Void)?
    /// Sees every key press before the first responder: ↩, esc and ↑/↓ must
    /// work while an entry's selectable text holds the focus.
    var onKey: ((NSEvent) -> Bool)?

    /// Off while a dictation runs that the window must not catch (see `holdKey`).
    var keyAllowed = true

    // Borderless panels refuse key by default; this one needs the keys.
    override var canBecomeKey: Bool { keyAllowed }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    // No close button to click: Cmd+W and the menu's Close come here.
    override func performClose(_ sender: Any?) { onClose?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }  // Escape (positional)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    /// Xhisper is usually not the active app (the panel never activates it), so
    /// the editing shortcuts are sent to the first responder from here rather
    /// than trusting the hidden main menu to see them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command || mods == [.command, .shift],
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = mods.contains(.shift)
        let action: Selector
        switch key {
        case "w" where !shift: onClose?(); return true
        case "c" where !shift: action = #selector(NSText.copy(_:))
        case "x" where !shift: action = #selector(NSText.cut(_:))
        case "v" where !shift: action = #selector(NSText.paste(_:))
        case "a" where !shift: action = #selector(NSText.selectAll(_:))
        case "z": action = shift ? Selector(("redo:")) : Selector(("undo:"))
        default: return false
        }
        // Our own first responder first: NSApp's key window is not this one
        // while another app is active.
        if let responder = firstResponder, responder.tryToPerform(action, with: self) { return true }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

/// The window's content view: hands out the 6 pt edge band for resizing
/// (a borderless window gets no resize edges from AppKit), the rest to the card.
final class HistoryRootView: NSView {
    var visibleFrame: () -> NSRect = { NSScreen.main?.visibleFrame ?? .zero }
    var onResized: (() -> Void)?
    private var drag: (edges: HistoryLayout.Edges, frame: NSRect, mouse: NSPoint)?
    private var resizeCursorShown = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        // activeAlways: Xhisper is usually not the active app.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func edges(_ windowPoint: NSPoint) -> HistoryLayout.Edges {
        HistoryLayout.edges(at: convert(windowPoint, from: nil), in: bounds.size)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        if !HistoryLayout.edges(at: local, in: bounds.size).isEmpty { return self }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    static func cursor(for e: HistoryLayout.Edges) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch (e.contains(.top), e.contains(.bottom), e.contains(.left), e.contains(.right)) {
            case (true, _, true, _): position = .topLeft
            case (true, _, _, true): position = .topRight
            case (_, true, true, _): position = .bottomLeft
            case (_, true, _, true): position = .bottomRight
            case (true, _, _, _): position = .top
            case (_, true, _, _): position = .bottom
            case (_, _, true, _): position = .left
            default: position = .right
            }
            return .frameResize(position: position, directions: .all)
        }
        if e == .left || e == .right { return .resizeLeftRight }
        if e == .top || e == .bottom { return .resizeUpDown }
        return .crosshair  // no public diagonal resize cursor before macOS 15
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let e = edges(event.locationInWindow)
        if !e.isEmpty {
            HistoryRootView.cursor(for: e).set()
            resizeCursorShown = true
        } else if resizeCursorShown {
            NSCursor.arrow.set()
            resizeCursorShown = false
        }
    }

    override func mouseExited(with event: NSEvent) {
        if resizeCursorShown && drag == nil { NSCursor.arrow.set(); resizeCursorShown = false }
    }

    override func mouseDown(with event: NSEvent) {
        let e = edges(event.locationInWindow)
        guard !e.isEmpty, let window = window else { super.mouseDown(with: event); return }
        drag = (e, window.frame, NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let d = drag, let window = window else { return }
        let m = NSEvent.mouseLocation
        let frame = HistoryLayout.resize(d.frame, edges: d.edges, dx: m.x - d.mouse.x, dy: m.y - d.mouse.y,
                                         visible: visibleFrame())
        window.setFrame(frame, display: true)
        HistoryRootView.cursor(for: d.edges).set()
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        onResized?()
    }
}

/// The 44 pt header: mark, title, close. It is the window's drag area.
final class HeaderView: NSView {
    let close = CloseButton()
    private let separator = HistoryStyle.line()
    private var scrolled = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let mark = BarsView(heights: [5, 9, 14, 8, 11], barWidth: 2, gap: 1.5, radius: 1,
                            color: HistoryStyle.inkPrimary, boxHeight: 14)
        let title = HistoryStyle.label("History", HistoryStyle.font(13, .semibold), HistoryStyle.inkPrimary)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        separator.alphaValue = 0
        for v in [mark, title, close, separator] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            mark.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 7),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 28),
            close.heightAnchor.constraint(equalToConstant: 28),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }
    // The first click drags, even when the panel is not key.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Everything but the close button belongs to the drag area.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === close || hit.isDescendant(of: close) ? hit : self
    }

    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    /// The bottom separator shows only while the list is scrolled (120 ms, linear).
    func setScrolled(_ on: Bool) {
        guard on != scrolled else { return }
        scrolled = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .linear)
            separator.animator().alphaValue = on ? 1 : 0
        }
    }
}

typealias FooterHint = (key: String, label: String)

/// The 32 pt footer: keycap hints on the left, one right-aligned.
final class FooterView: NSView {
    private let leading = NSStackView()
    private let trailing = NSStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let line = HistoryStyle.line()
        addSubview(line)
        for s in [leading, trailing] {
            s.orientation = .horizontal
            s.alignment = .centerY
            s.spacing = 16
            s.translatesAutoresizingMaskIntoConstraints = false
            addSubview(s)
        }
        leading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            leading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            leading.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
            leading.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -16),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func setHints(_ hints: [FooterHint], trailing end: FooterHint?) {
        leading.arrangedSubviews.forEach { $0.removeFromSuperview() }
        trailing.arrangedSubviews.forEach { $0.removeFromSuperview() }
        hints.forEach { leading.addArrangedSubview(FooterView.hint($0)) }
        if let end = end { trailing.addArrangedSubview(FooterView.hint(end)) }
    }

    /// Keycap (18 tall, min 18 wide, radius 5, padding 0 5), 6 pt, label.
    static func hint(_ h: FooterHint) -> NSView {
        let key = HistoryStyle.label(h.key, HistoryStyle.font(11, .medium), HistoryStyle.inkLabel)
        key.alignment = .center
        key.translatesAutoresizingMaskIntoConstraints = false
        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = HistoryStyle.keycap.cgColor
        cap.layer?.cornerRadius = 5
        cap.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(key)
        let snug = cap.widthAnchor.constraint(equalTo: key.widthAnchor, constant: 10)
        snug.priority = .defaultHigh
        NSLayoutConstraint.activate([
            cap.heightAnchor.constraint(equalToConstant: 18),
            cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            cap.widthAnchor.constraint(greaterThanOrEqualTo: key.widthAnchor, constant: 10),
            snug,
            key.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
            key.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
        ])
        let label = HistoryStyle.label(h.label, HistoryStyle.font(11), HistoryStyle.inkSecondary)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [cap, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        return stack
    }
}
