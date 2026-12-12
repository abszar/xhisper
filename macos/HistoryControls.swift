import AppKit

// History window controls: buttons, chips, toasts, scroller, edit field.

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Rounded bars drawn with Core Graphics, like the pill's: the header mark and
/// the empty state.
final class BarsView: NSView {
    let heights: [CGFloat], barWidth: CGFloat, gap: CGFloat, radius: CGFloat, color: NSColor, boxHeight: CGFloat

    init(heights: [CGFloat], barWidth: CGFloat, gap: CGFloat, radius: CGFloat, color: NSColor, boxHeight: CGFloat) {
        self.heights = heights; self.barWidth = barWidth; self.gap = gap
        self.radius = radius; self.color = color; self.boxHeight = boxHeight
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(heights.count) * barWidth + CGFloat(max(0, heights.count - 1)) * gap, height: boxHeight)
    }
    override func isAccessibilityElement() -> Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.setFillColor(color.cgColor)
        for (i, h) in heights.enumerated() {
            let r = CGRect(x: CGFloat(i) * (barWidth + gap), y: (bounds.height - h) / 2, width: barWidth, height: h)
            cg.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        cg.fillPath()
    }
}

/// An image view that keeps its tint inside the vibrant card.
final class PlainImageView: NSImageView {
    override var allowsVibrancy: Bool { false }
}

/// A hand-drawn control (A9 §5): hover fades 80 ms linear, pressed is
/// instant, the whole frame is the hit area, the first click counts (the
/// panel's app is usually not active), and under Full Keyboard Access it
/// takes focus with the design's ring (2 pt, ink.primary 0.6, offset 1).
class PressableView: NSView {
    var action: (() -> Void)?
    private(set) var hovered = false, pressed = false
    /// Ignores clicks and hover changes (the Copied capsule).
    var inert = false
    /// Focus gained / lost: a row shows its hidden actions while one has it.
    var onFocus: ((Bool) -> Void)?
    private let ring = HistoryStyle.focusRing(around: .zero, radius: 0)

    /// Where the ring goes (it sits 1 pt outside this), in own coordinates.
    var ringRect: CGRect { bounds }
    var ringRadius: CGFloat { 14 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        if #available(macOS 14.0, *) { clipsToBounds = false }  // the focus ring sits outside
        layer?.addSublayer(ring)
        focusRingType = .none
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Redraw for the current hover / pressed state.
    func stateChanged(animated: Bool) {}

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = ringRect.insetBy(dx: -3, dy: -3)
        ring.cornerRadius = ringRadius + 3
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    // The whole frame is the control (subviews would take the clicks).
    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }

    override func mouseEntered(with event: NSEvent) { hovered = true; if !inert { stateChanged(animated: true) } }
    override func mouseExited(with event: NSEvent) { hovered = false; if !inert { stateChanged(animated: true) } }

    override func mouseDown(with event: NSEvent) {
        guard !inert else { return }
        pressed = true
        stateChanged(animated: false)
    }
    override func mouseDragged(with event: NSEvent) {
        guard !inert else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if inside != pressed { pressed = inside; stateChanged(animated: false) }
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let was = pressed
        pressed = false
        guard !inert else { return }
        stateChanged(animated: false)
        if inside && was { action?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard !inert else { return false }
        action?()
        return true
    }

    // Keyboard focus only with Full Keyboard Access, like a native button:
    // otherwise a click would leave the ring on.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var canBecomeKeyView: Bool { NSApp.isFullKeyboardAccessEnabled }
    override func becomeFirstResponder() -> Bool { ring.isHidden = false; onFocus?(true); return true }
    override func resignFirstResponder() -> Bool { ring.isHidden = true; onFocus?(false); return true }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { if !inert { action?() } } else { super.keyDown(with: event) }
    }
}

/// The header's close button: a 24 pt circle in a 28 pt hit area.
final class CloseButton: PressableView {
    private let circle = NSView()
    private let glyph = PlainImageView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        circle.frame = NSRect(x: 2, y: 2, width: 24, height: 24)
        circle.wantsLayer = true
        circle.layer?.cornerRadius = 12
        addSubview(circle)
        glyph.image = HistoryStyle.symbol("xmark", 10, .semibold)
        glyph.contentTintColor = HistoryStyle.inkLabel
        glyph.frame = bounds
        glyph.imageScaling = .scaleNone
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        toolTip = "Close (esc)"
        setAccessibilityLabel("Close")
        stateChanged(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 28) }
    override var ringRect: CGRect { circle.frame }
    override var ringRadius: CGFloat { 12 }

    /// Fills white 0.08 / 0.16 / 0.24.
    override func stateChanged(animated: Bool) {
        let f = HistoryStyle.closeFill
        HistoryStyle.setFill(circle.layer, HistoryStyle.white(pressed ? f.pressed : hovered ? f.hover : f.rest),
                             duration: animated ? 0.08 : 0)
    }
}

/// A segmented control of the header (spec "Window"): History | Stats, and the
/// Stats range. Track padding 2, gap 2, radius 12, white 6 %; segments 20
/// high, padding 0 10, radius 10, 12 medium in secondary ink, primary ink on
/// hover, selected white 14 % + primary ink. A click picks a segment and
/// calls `onSelect`; setting `selected` does not. `inert` (an edit is open):
/// 40 % and no clicks.
final class SegmentedControl: NSView {
    private let segments: [Segment]
    var onSelect: ((Int) -> Void)?
    var selected = 0 {
        didSet { for (i, s) in segments.enumerated() { s.isOn = i == selected } }
    }
    var inert = false {
        didSet {
            guard inert != oldValue else { return }
            segments.forEach { $0.inert = inert }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = HistoryStyle.reduceMotion ? 0 : (inert ? 0.18 : 0.15)  // as the dimmed list rows
                ctx.timingFunction = Curve.std.timing
                animator().alphaValue = inert ? HistoryStyle.dim : 1
            }
        }
    }

    init(titles: [String]) {
        segments = titles.map { Segment(title: $0) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = HistoryStyle.separator.cgColor  // white 6 %
        let stack = NSStackView(views: segments)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 24),
        ])
        for (i, s) in segments.enumerated() {
            s.action = { [unowned self] in self.pick(i) }
        }
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        selected = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // The track between segments is part of the control: it does not drag the window.
    override func mouseDown(with event: NSEvent) {}

    private func pick(_ i: Int) {
        guard !inert, i != selected else { return }
        selected = i
        onSelect?(i)
    }

    /// One segment: its own fill and label; the first click counts (PressableView).
    private final class Segment: PressableView {
        private let label: NSTextField
        var isOn = false {
            didSet {
                guard isOn != oldValue else { return }
                setAccessibilityValue(isOn ? 1 : 0)
                stateChanged(animated: true)
            }
        }

        // An edit opening or closing under the pointer: the hover ink follows.
        override var inert: Bool {
            didSet { if inert != oldValue { stateChanged(animated: true) } }
        }

        init(title: String) {
            label = HistoryStyle.label(title, HistoryStyle.font(12, .medium), HistoryStyle.inkSecondary)
            super.init(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
            layer?.cornerRadius = 10
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setAccessibilityElement(false)
            addSubview(label)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 20),
                widthAnchor.constraint(equalTo: label.widthAnchor, constant: 20),
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            setAccessibilityRole(.radioButton)
            setAccessibilityLabel(title)
            setAccessibilityValue(0)
            stateChanged(animated: false)
        }
        required init?(coder: NSCoder) { fatalError() }

        override var ringRadius: CGFloat { 10 }

        override func stateChanged(animated: Bool) {
            HistoryStyle.setFill(layer, HistoryStyle.white(isOn ? 0.14 : 0), duration: animated ? 0.08 : 0)
            label.textColor = isOn || (hovered && !inert) ? HistoryStyle.inkPrimary : HistoryStyle.inkSecondary
        }
    }
}

/// An empty state (A6): seven bars, a title and one line of help, centred in
/// its area and raised 22 pt. History's (no dictations) and Stats' (no line
/// in the range).
final class EmptyStateView: NSView {
    private let title = HistoryStyle.label("", HistoryStyle.font(13, .semibold), HistoryStyle.inkPrimary.withAlphaComponent(0.9))
    private let body = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let bars = BarsView(heights: [6, 10, 15, 20, 15, 10, 6], barWidth: 4, gap: 3, radius: 2,
                            color: HistoryStyle.inkPrimary.withAlphaComponent(0.35), boxHeight: 28)
        body.isSelectable = false
        body.preferredMaxLayoutWidth = 250
        body.widthAnchor.constraint(lessThanOrEqualToConstant: 250).isActive = true
        let stack = NSStackView(views: [bars, title, body])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setCustomSpacing(14, after: bars)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -22),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, body: String) {
        self.title.stringValue = title
        self.body.attributedStringValue = HistoryStyle.text(body, font: HistoryStyle.font(12), color: HistoryStyle.inkSecondary,
                                                            lineHeight: 17, alignment: .center)
    }
}

/// An action capsule of the right pane (A9 §5, §6): the primary (Paste, or
/// Copy without a paste target; Save) and the ghost (Copy, Edit, Cancel).
/// Copy turns into "✓ Copied" for a moment (`showCopied`): the green capsule
/// for the ghost, the label on the primary's own fill.
final class RowButton: PressableView {
    enum Style {
        case primary(String)
        case ghost(String)
    }

    let style: Style
    private let fill = NSView()  // the capsule; clips the crossfading content
    private let rest = NSStackView()
    private let copied = NSStackView()
    private var returnGlyph: NSImageView?
    private var width: NSLayoutConstraint!
    private var tween: Tween?
    private var saved: (tip: String?, label: String?) = (nil, nil)

    init(_ style: Style, label: String, tooltip: String?, height: CGFloat = 28) {
        self.style = style
        super.init(frame: NSRect(x: 0, y: 0, width: height, height: height))
        fill.wantsLayer = true
        fill.layer?.cornerRadius = height / 2
        fill.layer?.masksToBounds = true
        addSubview(fill)
        rest.orientation = .horizontal
        rest.alignment = .centerY
        rest.spacing = 6  // the ↩ glyph sits 6 after the label
        switch style {
        case .primary(let title):
            rest.addArrangedSubview(HistoryStyle.label(title, HistoryStyle.font(12, .semibold), HistoryStyle.primaryInk))
        case .ghost(let title):
            rest.addArrangedSubview(HistoryStyle.label(title, HistoryStyle.font(12, .medium), HistoryStyle.inkPrimary))
        }
        fill.addSubview(rest)
        let ink = isGhost ? HistoryStyle.success : HistoryStyle.primaryInk
        let check = PlainImageView()
        check.image = HistoryStyle.symbol("checkmark", 11, .bold)
        check.contentTintColor = ink
        check.imageScaling = .scaleNone
        copied.addArrangedSubview(check)
        copied.addArrangedSubview(HistoryStyle.label("Copied", HistoryStyle.font(12, .semibold), ink))
        copied.orientation = .horizontal
        copied.alignment = .centerY
        copied.spacing = 5
        copied.alphaValue = 0
        fill.addSubview(copied)
        for v in rest.arrangedSubviews + copied.arrangedSubviews + [rest, copied] { v.setAccessibilityElement(false) }

        toolTip = tooltip
        setAccessibilityLabel(label)
        width = widthAnchor.constraint(equalToConstant: restWidth)
        NSLayoutConstraint.activate([width, heightAnchor.constraint(equalToConstant: height)])
        stateChanged(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var isGhost: Bool { if case .ghost = style { return true } else { return false } }

    override var ringRadius: CGFloat { bounds.height / 2 }

    /// Padding 0 12 (primary) / 0 11 (ghost) around the label (and ↩).
    private var restWidth: CGFloat { (isGhost ? 22 : 24) + rest.fittingSize.width }
    /// Copied: padding L9 R11 on the green capsule; L10 R12 on the primary.
    private var copiedWidth: CGFloat { copied.fittingSize.width + (isGhost ? 20 : 22) }

    override func layout() {
        super.layout()
        fill.frame = bounds
        let r = rest.fittingSize
        rest.frame = NSRect(x: ((bounds.width - r.width) / 2).rounded(), y: ((bounds.height - r.height) / 2).rounded(),
                            width: r.width, height: r.height)
        let c = copied.fittingSize
        copied.frame = NSRect(x: isGhost ? 9 : 10, y: ((bounds.height - c.height) / 2).rounded(), width: c.width, height: c.height)
    }

    private var restFill: NSColor {
        switch style {
        case .primary:
            return pressed ? HistoryStyle.primaryPressed : hovered ? HistoryStyle.primaryHover : HistoryStyle.primary
        case .ghost:
            let f = HistoryStyle.ghostFill
            return HistoryStyle.white(pressed ? f.pressed : hovered ? f.hover : f.rest)
        }
    }

    override func stateChanged(animated: Bool) {
        HistoryStyle.setFill(fill.layer, restFill, duration: animated ? 0.08 : 0)
    }

    /// The primary capsule that ↩ triggers shows ↩ (SF return, 10 semibold,
    /// primary.ink at 0.5) 6 after its label.
    func setReturnGlyph(_ on: Bool) {
        guard on != (returnGlyph != nil) else { return }
        if on {
            let g = PlainImageView()
            g.image = HistoryStyle.symbol("return", 10, .semibold)
            g.contentTintColor = HistoryStyle.primaryInk.withAlphaComponent(0.5)
            g.imageScaling = .scaleNone
            g.setAccessibilityElement(false)
            rest.addArrangedSubview(g)
            returnGlyph = g
        } else {
            returnGlyph?.removeFromSuperview()
            returnGlyph = nil
        }
        if !inert { width.constant = restWidth }
        needsLayout = true
    }

    /// Copied (A9 §7): 160 ms std widen + crossfade into the check and
    /// "Copied", hold 1200, 200 ms std back. Not clickable meanwhile.
    /// `shown` runs once the check is in (at once if it already is).
    func showCopied(shown: (() -> Void)? = nil) {
        if inert { shown?(); return }
        inert = true
        saved = (toolTip, accessibilityLabel())
        toolTip = nil
        setAccessibilityLabel("Copied")
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        let fromFill = restFill
        let toFill = isGhost ? HistoryStyle.successFill : HistoryStyle.primary
        let w0 = width.constant, w1 = copiedWidth
        tween?.stop()
        tween = Tween(duration: 0.16, curve: .std, step: { [weak self] e in
            guard let self = self else { return }
            self.width.constant = w0 + (w1 - w0) * e
            self.rest.alphaValue = 1 - e
            self.copied.alphaValue = e
            self.fill.layer?.backgroundColor = HistoryStyle.mix(fromFill, toFill, e).cgColor
        }, done: { [weak self] in
            shown?()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self?.hideCopied() }
        })
    }

    private func hideCopied() {
        let fromFill = isGhost ? HistoryStyle.successFill : HistoryStyle.primary
        let w0 = width.constant
        tween?.stop()
        tween = Tween(duration: 0.2, curve: .std, step: { [weak self] e in
            guard let self = self else { return }
            // Back to whatever the pointer says now (hovered or not).
            self.width.constant = w0 + (self.restWidth - w0) * e
            self.rest.alphaValue = e
            self.copied.alphaValue = 1 - e
            self.fill.layer?.backgroundColor = HistoryStyle.mix(fromFill, self.restFill, e).cgColor
        }, done: { [weak self] in
            guard let self = self else { return }
            self.inert = false
            self.toolTip = self.saved.tip
            self.setAccessibilityLabel(self.saved.label)
            self.stateChanged(animated: false)
        })
    }
}

/// The edit field (spec "Edit"): the right pane's text area becomes it. Plain
/// 14 / 22.4 text on black 0.28, a 1 pt border (237,232,217 @0.55; error
/// colour after a failed save), radius 8, padding 7, undo on, caret
/// ink.primary, no focus ring. It fills the area it is given and scrolls.
final class EditField: NSView {
    let textView: NSTextView
    private let scroll = NSScrollView()

    var failed = false {
        didSet { layer?.borderColor = (failed ? HistoryStyle.error : HistoryStyle.fieldBorder).cgColor }
    }

    init(text: String) {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40), textContainer: container)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1  // drawn inside the bounds
        layer?.borderColor = HistoryStyle.fieldBorder.cgColor
        layer?.backgroundColor = HistoryStyle.fieldFill.cgColor
        layer?.masksToBounds = true

        let f = HistoryStyle.font(PaneLayout.detailFont)
        let lineHeight = PaneLayout.detailLineHeight
        let p = HistoryStyle.paragraph(lineHeight: lineHeight,
                                       direction: HistoryStore.isRightToLeft(text) ? .rightToLeft : .natural)
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: HistoryStyle.inkPrimary, .paragraphStyle: p,
                                                    .baselineOffset: HistoryStyle.lift(f, lineHeight: lineHeight)]
        let tv = textView
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.focusRingType = .none
        tv.textContainerInset = NSSize(width: 7, height: 7)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.font = f
        tv.textColor = HistoryStyle.inkPrimary
        tv.insertionPointColor = HistoryStyle.inkPrimary
        tv.defaultParagraphStyle = p
        tv.typingAttributes = attrs
        // The dictation goes back as typed: no smart quotes, dashes or replacements.
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.usesFindBar = false
        tv.setAccessibilityLabel("Edit dictation")
        storage.setAttributedString(NSAttributedString(string: text, attributes: attrs))

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScroller = OverlayScroller()
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.documentView = tv
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            scroll.leftAnchor.constraint(equalTo: leftAnchor, constant: 1),
            scroll.rightAnchor.constraint(equalTo: rightAnchor, constant: -1),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The text view spans the field: a click below a short text still lands in it.
    override func layout() {
        super.layout()
        let inner = scroll.contentSize
        if abs(textView.frame.width - inner.width) > 0.5 { textView.setFrameSize(NSSize(width: inner.width, height: textView.frame.height)) }
        if textView.minSize.height != inner.height {
            textView.minSize = NSSize(width: 0, height: inner.height)
            textView.sizeToFit()  // grow to it now: minSize alone waits for the next edit
        }
    }

    /// Put the caret at the end of the text.
    func caretToEnd() {
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

/// A toast's chip, Unlearn or Retry (A9 §5, = the pill's chip): 24 tall,
/// padding 0 10, radius 12, white 0.10 / 0.22 / 0.30, 12 medium ink.primary,
/// in a 28 pt hit area.
final class ToastChip: PressableView {
    private let capsule = NSView()
    private let label: NSTextField

    init(_ title: String) {
        label = HistoryStyle.label(title, HistoryStyle.font(12, .medium), HistoryStyle.inkPrimary)
        super.init(frame: NSRect(x: 0, y: 0, width: 60, height: 28))
        capsule.wantsLayer = true
        capsule.layer?.cornerRadius = 12
        addSubview(capsule)
        label.setAccessibilityElement(false)
        addSubview(label)
        setAccessibilityLabel(title)
        let w = (label.fittingSize.width + 20).rounded(.up)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: w), heightAnchor.constraint(equalToConstant: 28)])
        stateChanged(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var ringRect: CGRect { capsule.frame }
    override var ringRadius: CGFloat { 12 }

    override func layout() {
        super.layout()
        capsule.frame = NSRect(x: 0, y: ((bounds.height - 24) / 2).rounded(), width: bounds.width, height: 24)
        let l = label.fittingSize
        label.frame = NSRect(x: ((bounds.width - l.width) / 2).rounded(), y: ((bounds.height - l.height) / 2).rounded(),
                             width: l.width, height: l.height)
    }

    override func stateChanged(animated: Bool) {
        let f = HistoryStyle.chipFill
        HistoryStyle.setFill(capsule.layer, HistoryStyle.white(pressed ? f.pressed : hovered ? f.hover : f.rest),
                             duration: animated ? 0.08 : 0)
    }
}

/// The feedback toast (A4, A9 §4): 34 tall, radius 17, surface 40,40,40 @0.98,
/// edge white 0.10, shadow 0 6 16 black 0.4; icon, text, optional chip, 8
/// apart; padding L12 R14 (R5 with a chip).
final class ToastView: NSView {
    var onHover: ((Bool) -> Void)?
    let chip: ToastChip?
    let message: String

    init(icon: NSImage?, tint: NSColor?, text: NSAttributedString, chip: ToastChip?) {
        self.chip = chip
        message = text.string
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        if #available(macOS 14.0, *) { clipsToBounds = false }  // the shadow
        layer?.backgroundColor = HistoryStyle.toastSurface.cgColor
        layer?.cornerRadius = 17
        layer?.borderWidth = 1  // inside the bounds
        layer?.borderColor = HistoryStyle.floatEdge.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.4
        layer?.shadowRadius = 8  // CSS blur 16
        layer?.shadowOffset = CGSize(width: 0, height: -6)  // 6 down (y up)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let icon = icon {
            let v = PlainImageView()
            v.image = icon
            v.contentTintColor = tint
            v.imageScaling = .scaleNone
            v.setAccessibilityElement(false)
            stack.addArrangedSubview(v)
        }
        let label = NSTextField(labelWithAttributedString: text)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(label)
        if let chip = chip { stack.addArrangedSubview(chip) }
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: chip == nil ? -14 : -5),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(message)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 17, cornerHeight: 17, transform: nil)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    // Swallow clicks on the toast body: they must not reach the rows under it.
    override func mouseDown(with event: NSEvent) {}
}

/// The "N new" chip (A7, A9 §4): 24 tall, radius 12, padding L8 R10, surface
/// 48,48,48 @0.98, edge white 0.10, arrow.up 9 semibold 4 before 11 medium
/// ink.primary. A click scrolls the list to the top.
final class NewChip: PressableView {
    private let label = HistoryStyle.label("", HistoryStyle.font(11, .medium), HistoryStyle.inkPrimary)
    private let arrow = PlainImageView()
    private var width: NSLayoutConstraint!

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 60, height: 24))
        if #available(macOS 14.0, *) { clipsToBounds = false }
        layer?.backgroundColor = HistoryStyle.chipSurface.cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = HistoryStyle.floatEdge.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.4
        layer?.shadowRadius = 6  // mockup: 0 4 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        arrow.image = HistoryStyle.symbol("arrow.up", 9, .semibold)
        arrow.contentTintColor = HistoryStyle.inkPrimary
        arrow.imageScaling = .scaleNone
        for v in [arrow, label] as [NSView] { v.setAccessibilityElement(false); addSubview(v) }
        width = widthAnchor.constraint(equalToConstant: 60)
        NSLayoutConstraint.activate([width, heightAnchor.constraint(equalToConstant: 24)])
        toolTip = "Scroll to the newest"
    }
    required init?(coder: NSCoder) { fatalError() }

    override var ringRadius: CGFloat { 12 }

    func setCount(_ n: Int) {
        label.stringValue = HistoryLayout.newChipLabel(n)
        setAccessibilityLabel(n == 1 ? "1 new dictation" : "\(n) new dictations")
        width.constant = (8 + (arrow.image?.size.width ?? 9) + 4 + label.fittingSize.width + 10).rounded(.up)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
        let a = arrow.image?.size ?? .zero, l = label.fittingSize
        arrow.frame = NSRect(x: 8, y: ((bounds.height - a.height) / 2).rounded(), width: a.width, height: a.height)
        label.frame = NSRect(x: arrow.frame.maxX + 4, y: ((bounds.height - l.height) / 2).rounded(), width: l.width, height: l.height)
    }
}

/// Overlay scroller: a 6 pt knob, white 0.32, no track.
final class OverlayScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func drawKnob() {
        let r = rect(for: .knob)
        guard r.height > 4 else { return }
        let knob = NSRect(x: (r.midX - 3).rounded(), y: r.minY + 2, width: 6, height: r.height - 4)
        HistoryStyle.white(0.32).setFill()
        NSBezierPath(roundedRect: knob, xRadius: 3, yRadius: 3).fill()
    }
}
