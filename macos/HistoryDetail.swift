import AppKit

// The History tab's right pane (spec "Right pane"): the selected dictation in
// full, with Paste / Copy / Edit always in the same place. Edit turns the text
// into a field with Save / Cancel.

extension AppIcon {
    /// The name shown for a history entry's app: the app's own, else (no
    /// longer installed) the last part of its id. "" for no app.
    static func shownName(bundleID: String) -> String {
        guard !bundleID.isEmpty else { return "" }
        return name(bundleID: bundleID) ?? HistoryStore.fallbackAppName(bundleID)
    }
}

/// The entry's text: selectable, not editable, TextKit 1 (layout-manager
/// rects for the learned-word highlight). The highlight is drawn under the
/// glyphs, outside the text storage, so Copy never sees it.
final class DetailTextView: NSTextView {
    /// Learned-word boxes in the view's coordinates, and their fade (0...1).
    var marks: [CGRect] = [] { didSet { needsDisplay = true } }
    var markAlpha: CGFloat = 1 { didSet { needsDisplay = true } }

    static func make() -> DetailTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let v = DetailTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40), textContainer: container)
        v.isEditable = false
        v.isSelectable = true
        v.isRichText = false
        v.drawsBackground = false
        v.textContainerInset = NSSize(width: 8, height: 0)  // the area runs 8 past the pane's padding
        v.isVerticallyResizable = true
        v.isHorizontallyResizable = false
        v.autoresizingMask = [.width]
        v.minSize = .zero
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.allowsUndo = false
        v.usesFindBar = false
        v.focusRingType = .none
        v.setAccessibilityLabel("Dictation")
        return v
    }

    override func draw(_ dirtyRect: NSRect) {
        if !marks.isEmpty, markAlpha > 0 {
            HistoryStyle.learnedHighlight.withAlphaComponent(HistoryStyle.learnedHighlight.alphaComponent * markAlpha).setFill()
            for r in marks where r.intersects(dirtyRect) { NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill() }
        }
        super.draw(dirtyRect)  // no background of its own: the boxes stay under the text
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // ⌘C copies plain text: as RTF it would carry the window's light ink
    // into the app it is pasted in.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
}

/// Padding 16 20 14: the meta line (icon 18, app name, long time, words), the
/// text 14 below it (14 / 22.4, scrolls), the action row 12 below that.
final class HistoryDetailView: NSView {
    var onPaste: (() -> Void)?, onCopy: (() -> Void)?, onEdit: (() -> Void)?, onSave: (() -> Void)?, onCancel: (() -> Void)?
    /// Non-nil while editing.
    private(set) var editor: EditField?
    private let icon = PlainImageView()
    private let name = HistoryStyle.label("", HistoryStyle.font(12, .semibold), HistoryStyle.inkPrimary)
    private let time = HistoryStyle.label("", .monospacedDigitSystemFont(ofSize: 11, weight: .regular), HistoryStyle.inkSecondary)
    private let words = HistoryStyle.label("", .monospacedDigitSystemFont(ofSize: 11, weight: .regular), HistoryStyle.inkSecondary)
    private let meta = NSStackView()
    private let textScroll = NSScrollView()
    private let textView = DetailTextView.make()
    private let actions = NSStackView()
    private var entry: HistoryEntry?
    private var now = Date()
    /// The paste app the view actions were built for (nil: Copy is the primary).
    private var pasteName: String?
    private var copyButton: RowButton?
    private var markFade: Tween?

    /// Toasts sit 12 above this (spec, toasts "centred on the right pane").
    var actionsTop: NSLayoutYAxisAnchor { actions.topAnchor }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        let pad = PaneLayout.detailPadding
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        for l in [name, time, words] {
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 1
        }
        name.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(740), for: .horizontal)
        time.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(730), for: .horizontal)
        words.setContentCompressionResistancePriority(.required, for: .horizontal)
        words.translatesAutoresizingMaskIntoConstraints = false
        meta.orientation = .horizontal
        meta.alignment = .centerY
        meta.spacing = 8
        meta.translatesAutoresizingMaskIntoConstraints = false
        for v in [icon, name, time] as [NSView] { meta.addArrangedSubview(v) }
        meta.setCustomSpacing(12, after: name)  // the mockup's 4 more after the name

        textScroll.drawsBackground = false
        textScroll.borderType = .noBorder
        textScroll.hasVerticalScroller = true
        textScroll.hasHorizontalScroller = false
        textScroll.verticalScroller = OverlayScroller()
        textScroll.scrollerStyle = .overlay
        textScroll.scrollerKnobStyle = .light
        textScroll.autohidesScrollers = true
        textScroll.automaticallyAdjustsContentInsets = false
        textScroll.contentInsets = NSEdgeInsetsZero
        textScroll.documentView = textView
        textScroll.translatesAutoresizingMaskIntoConstraints = false

        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false

        for v in [meta, words, textScroll, actions] as [NSView] { addSubview(v) }
        let area = pad.side - 8  // the text area runs 8 past the padding (its own inset)
        NSLayoutConstraint.activate([
            meta.topAnchor.constraint(equalTo: topAnchor, constant: pad.top),
            meta.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad.side),
            meta.heightAnchor.constraint(equalToConstant: PaneLayout.rowIcon),
            meta.trailingAnchor.constraint(lessThanOrEqualTo: words.leadingAnchor, constant: -8),
            icon.widthAnchor.constraint(equalToConstant: PaneLayout.rowIcon),
            icon.heightAnchor.constraint(equalToConstant: PaneLayout.rowIcon),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad.side),
            words.centerYAnchor.constraint(equalTo: meta.centerYAnchor),
            textScroll.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 14),
            textScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: area),
            textScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -area),
            textScroll.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -12),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad.side),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad.bottom),
            actions.heightAnchor.constraint(equalToConstant: PaneLayout.actionHeight),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The text view follows the scroll view's width (it is sized by hand,
    /// not by constraints).
    override func layout() {
        super.layout()
        let width = textScroll.contentSize.width
        if abs(textView.frame.width - width) > 0.5 { textView.setFrameSize(NSSize(width: width, height: textView.frame.height)) }
    }

    /// Show `entry` (nil: nothing selected). A different entry starts at the
    /// top of its text. `pasteAppName` nil: no paste target, Copy is the primary.
    func show(_ entry: HistoryEntry?, pasteAppName: String?, now: Date) {
        self.now = now
        if HistoryLayout.rebuildActions(empty: actions.arrangedSubviews.isEmpty, pasteChanged: pasteAppName != pasteName,
                                        entryChanged: entry != self.entry, copiedShowing: copyButton?.inert == true) {
            pasteName = pasteAppName
            setViewActions()
        }
        guard entry != self.entry else { refreshTime(now: now); return }
        self.entry = entry
        setText(entry)
    }

    /// The Copy button's Copied morph; `shown` runs once the check is in.
    func showCopied(shown: (() -> Void)?) {
        if let b = copyButton { b.showCopied(shown: shown) } else { shown?() }
    }

    /// The text area becomes the field (same place, black 28 %, border, padding
    /// 7), the actions Save ↩ and Cancel, the time gains " · Editing".
    func beginEdit(delegate: NSTextViewDelegate) {
        guard editor == nil, let entry = entry else { return }
        clearMarks()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let field = EditField(text: entry.text)
        field.textView.delegate = delegate
        addSubview(field)
        let area = PaneLayout.detailPadding.side - 8
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: meta.bottomAnchor, constant: 7),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: area),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -area),
            field.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -12),
        ])
        editor = field
        let save = RowButton(.primary("Save"), label: "Save", tooltip: nil, height: PaneLayout.actionHeight)
        save.setReturnGlyph(true)
        save.action = { [unowned self] in self.onSave?() }
        let cancel = RowButton(.ghost("Cancel"), label: "Cancel", tooltip: nil, height: PaneLayout.actionHeight)
        cancel.action = { [unowned self] in self.onCancel?() }
        setActions([save, cancel])
        copyButton = nil
        refreshTime(now: now)
        crossfade(in: field, out: textScroll, duration: 0.18)
    }

    /// Back to the text, showing `entry` (the saved text, or the old one),
    /// with the actions for today's paste target.
    func endEdit(showing entry: HistoryEntry, pasteAppName: String?) {
        guard let field = editor else { return }
        editor = nil
        self.entry = entry
        pasteName = pasteAppName
        setText(entry)
        setViewActions()
        crossfade(in: textScroll, out: field, duration: 0.15) { field.removeFromSuperview() }
    }

    func refreshTime(now: Date) {
        self.now = now
        guard let entry = entry else { time.stringValue = ""; return }
        time.stringValue = HistoryStore.longTime(entry.time, now: now) + (editor != nil ? " \u{00B7} Editing" : "")
    }

    /// The learned words get a 237,232,217 @0.16 box (radius 3) for 1500 ms,
    /// which then fades out over 600 ms (std).
    func highlightWords(_ words: [String]) {
        guard editor == nil, let lm = textView.layoutManager, let c = textView.textContainer else { return }
        lm.ensureLayout(for: c)
        let origin = textView.textContainerOrigin
        let f = HistoryStyle.font(PaneLayout.detailFont)
        // The box spans the glyphs (plus 1 pt, the mockup's spread), not the 22.4 line.
        let trim = max(0.5, (PaneLayout.detailLineHeight - (f.ascender - f.descender) - 2) / 2)
        let length = (textView.string as NSString).length
        let rects = HistoryLayout.wordRanges(words, in: textView.string).flatMap { r -> [CGRect] in
            guard NSMaxRange(r) <= length else { return [] }
            var out: [CGRect] = []
            let glyphs = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: c) { rect, _ in
                if rect.width > 0 { out.append(rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: trim)) }
            }
            return out
        }
        guard !rects.isEmpty else { return }
        markFade?.stop()
        textView.markAlpha = 1
        textView.marks = rects
        markFade = Tween(duration: 0.6, delay: 1.5, curve: .std, step: { [weak self] e in
            self?.textView.markAlpha = 1 - e
        }, done: { [weak self] in self?.clearMarks() })
    }

    // MARK: Private

    private func clearMarks() {
        markFade?.stop()
        markFade = nil
        textView.marks = []
    }

    private func setText(_ entry: HistoryEntry?) {
        clearMarks()
        let text = entry?.text ?? ""
        let app = entry?.app ?? ""
        let image = AppIconCache.image(app)
        icon.image = image
        icon.isHidden = image == nil
        name.stringValue = AppIcon.shownName(bundleID: app)
        name.isHidden = name.stringValue.isEmpty
        words.stringValue = entry == nil ? "" : HistoryStore.wordsLabel(HistoryStore.wordCount(text))
        refreshTime(now: now)
        textView.textStorage?.setAttributedString(
            HistoryStyle.entry(text, size: PaneLayout.detailFont, lineHeight: PaneLayout.detailLineHeight))
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        // Another entry starts at the top of its text (spec, "Right pane").
        textScroll.contentView.scroll(to: .zero)
        textScroll.reflectScrolledClipView(textScroll.contentView)
    }

    /// Paste ↩ · Copy · Edit, or without a paste target Copy ↩ · Edit.
    private func setViewActions() {
        let h = PaneLayout.actionHeight
        let edit = RowButton(.ghost("Edit"), label: "Edit", tooltip: "Edit", height: h)
        edit.action = { [unowned self] in self.onEdit?() }
        let copy: RowButton
        if let app = pasteName {
            let paste = RowButton(.primary("Paste"), label: "Paste", tooltip: "Paste into \(app)", height: h)
            paste.setReturnGlyph(true)
            paste.action = { [unowned self] in self.onPaste?() }
            copy = RowButton(.ghost("Copy"), label: "Copy", tooltip: "Copy", height: h)
            setActions([paste, copy, edit])
        } else {
            copy = RowButton(.primary("Copy"), label: "Copy", tooltip: "Copy", height: h)
            copy.setReturnGlyph(true)
            setActions([copy, edit])
        }
        copy.action = { [unowned self] in self.onCopy?() }
        copyButton = copy
    }

    private func setActions(_ buttons: [RowButton]) {
        actions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.forEach { actions.addArrangedSubview($0) }
    }

    /// Edit in / out (spec: 120 to 180 ms, none with Reduce Motion).
    private func crossfade(in shown: NSView, out hidden: NSView, duration: Double, done: (() -> Void)? = nil) {
        shown.isHidden = false
        let d = HistoryStyle.reduceMotion ? 0 : duration
        guard d > 0 else {
            shown.alphaValue = 1
            hidden.alphaValue = 1
            hidden.isHidden = true
            done?()
            return
        }
        shown.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = d
            ctx.timingFunction = Curve.std.timing
            shown.animator().alphaValue = 1
            hidden.animator().alphaValue = 0
        }, completionHandler: {
            // A later edit may have shown it again meanwhile.
            if hidden.alphaValue == 0 { hidden.isHidden = true; hidden.alphaValue = 1 }
            done?()
        })
    }
}
