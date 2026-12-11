import AppKit

// The History tab's left pane (spec "Left pane"): day labels and one 34 pt
// row per dictation (app icon, first line, short time), newest first.

/// App icons by bundle id, looked up once per process: the list asks for the
/// same few apps on every rebuild, and the right pane for the selected one.
enum AppIconCache {
    private static var images: [String: NSImage?] = [:]

    static func image(_ bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        if let hit = images[bundleID] { return hit }
        let image = AppIcon.image(bundleID: bundleID)
        images[bundleID] = image
        return image
    }
}

/// A day label (11, ink.secondary, padding 12 8 4; 4 on top for the first).
private final class DayLabelView: NSView {
    let text: String

    init(_ text: String, first: Bool) {
        self.text = text
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let label = HistoryStyle.label(text, HistoryStyle.font(11), HistoryStyle.inkSecondary)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: first ? 4 : 12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }
    required init?(coder: NSCoder) { fatalError() }

    // A click between the rows does nothing (and does not drag the window).
    override var mouseDownCanMoveWindow: Bool { false }
}

/// One dictation: 34 high, radius 9, padding 0 8; icon 18 (an empty slot when
/// the app is unknown), the first line (12, one line, ellipsis; right to left
/// text right-aligned), the short time (11, ink.secondary), 9 between.
final class HistoryListRow: NSView {
    let index: Int
    private(set) var entry: HistoryEntry
    var onClick: (() -> Void)?
    private let icon = PlainImageView()
    private let text = HistoryStyle.label("", HistoryStyle.font(12), HistoryStyle.inkLabel)
    private let time = HistoryStyle.label("", .monospacedDigitSystemFont(ofSize: 11, weight: .regular), HistoryStyle.inkSecondary)
    private var hovered = false
    private(set) var selected = false
    /// Beside an edit: 40 %, no hover, no clicks.
    private(set) var dimmed = false

    init(entry: HistoryEntry, index: Int, now: Date) {
        self.entry = entry
        self.index = index
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PaneLayout.rowRadius
        layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setAccessibilityElement(false)
        for l in [text, time] {
            l.translatesAutoresizingMaskIntoConstraints = false
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 1
            l.cell?.usesSingleLineMode = true
            l.setAccessibilityElement(false)
        }
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        time.setContentHuggingPriority(.required, for: .horizontal)
        for v in [icon, text, time] as [NSView] { addSubview(v) }
        let pad = PaneLayout.listPadding, gap = PaneLayout.rowGap, side = PaneLayout.rowIcon
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: PaneLayout.rowHeight),
            icon.leftAnchor.constraint(equalTo: leftAnchor, constant: pad),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: side),
            icon.heightAnchor.constraint(equalToConstant: side),
            text.leftAnchor.constraint(equalTo: icon.rightAnchor, constant: gap),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.rightAnchor.constraint(equalTo: time.leftAnchor, constant: -gap),
            time.rightAnchor.constraint(equalTo: rightAnchor, constant: -pad),
            time.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        update(entry, now: now)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Show `entry` (a saved edit changes its first line).
    func update(_ entry: HistoryEntry, now: Date) {
        self.entry = entry
        icon.image = AppIconCache.image(entry.app)
        let rtl = HistoryStore.isRightToLeft(entry.text)
        text.stringValue = HistoryStore.firstLine(entry.text)
        text.alignment = rtl ? .right : .left
        text.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        refreshTime(now: now)
        refresh(animated: false)
    }

    func refreshTime(now: Date) {
        time.stringValue = HistoryStore.shortTime(entry.time, now: now)
        setAccessibilityLabel([text.stringValue, time.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    func setSelected(_ on: Bool) {
        guard on != selected else { return }
        selected = on
        setAccessibilitySelected(on)
        refresh(animated: false)
    }

    func setDimmed(_ on: Bool, duration: Double) {
        guard on != dimmed else { return }
        dimmed = on
        refresh(animated: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = HistoryStyle.reduceMotion ? 0 : duration
            ctx.timingFunction = Curve.std.timing
            animator().alphaValue = on ? HistoryStyle.dim : 1
        }
    }

    /// Fill: selected white 9 % with the text in ink.primary, hover 4 % (100 ms).
    private func refresh(animated: Bool) {
        let fill = PaneLayout.rowFill(selected: selected, hovered: hovered && !dimmed)
        HistoryStyle.setFill(layer, HistoryStyle.white(fill), duration: animated ? 0.1 : 0)
        text.textColor = selected ? HistoryStyle.inkPrimary : HistoryStyle.inkLabel
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !dimmed, !isHidden, frame.contains(point) else { return nil }
        return self  // the whole row is the target, labels included
    }

    // The panel's app is usually not active: the first click selects.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseEntered(with event: NSEvent) { hovered = true; refresh(animated: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; refresh(animated: true) }
    override func mouseDown(with event: NSEvent) { if !dimmed { onClick?() } }
    override func accessibilityPerformPress() -> Bool {
        guard !dimmed else { return false }
        onClick?()
        return true
    }
}

/// The scrolling list: 274 wide (the controller sizes it), 8 padding, day
/// labels and rows built from `HistoryLayout.listItems`.
final class HistoryListView: NSView {
    /// A row was clicked: its entry index.
    var onSelect: ((Int) -> Void)?
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private var entries: [HistoryEntry] = []
    private var items: [HistoryLayout.ListItem] = []
    private var rows: [HistoryListRow] = []
    private var selected = 0
    /// The row being edited while the others are dimmed.
    private var dimmedExcept: Int?
    /// The clock of the last show / refresh (the snapshot's is fixed).
    private var now = Date()

    var isScrolled: Bool { scroll.contentView.bounds.minY > 0.5 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        let pad = PaneLayout.listPadding
        stack.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScroller = OverlayScroller()
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Dictations")
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Rebuild every label and row. The scroll position is kept (clamped):
    /// `select(_:reveal:)` moves it when asked.
    func show(_ entries: [HistoryEntry], selected: Int, now: Date) {
        let y = scroll.contentView.bounds.minY
        self.entries = entries
        self.selected = selected
        self.now = now
        items = HistoryLayout.listItems(entries, now: now)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = []
        for (n, item) in items.enumerated() {
            let view: NSView
            switch item {
            case let .day(text):
                view = DayLabelView(text, first: n == 0)
            case let .entry(i):
                let row = HistoryListRow(entry: entries[i], index: i, now: now)
                row.onClick = { [unowned self] in self.onSelect?(i) }
                row.setSelected(i == selected)
                if let keep = dimmedExcept, keep != i { row.setDimmed(true, duration: 0) }
                rows.append(row)
                view = row
            }
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * PaneLayout.listPadding).isActive = true
        }
        scrollTo(y: y)
    }

    func select(_ index: Int, reveal: Bool) {
        selected = index
        rows.forEach { $0.setSelected($0.index == index) }
        if reveal { self.reveal(index) }
    }

    /// After a saved edit: the row shows the new first line.
    func updateRow(_ index: Int, entry: HistoryEntry) {
        guard entries.indices.contains(index) else { return }
        entries[index] = entry
        row(index)?.update(entry, now: now)
    }

    /// Edit mode: every other row at 40 %, taking no clicks (in 180 ms, out 150 ms).
    func setDimmed(except index: Int, _ on: Bool) {
        dimmedExcept = on ? index : nil
        for row in rows where row.index != index { row.setDimmed(on, duration: on ? 0.18 : 0.15) }
    }

    /// The 30 s tick: short times age; a day change regroups the list.
    func refreshTimes(now: Date) {
        self.now = now
        if HistoryLayout.listItems(entries, now: now) != items {
            show(entries, selected: selected, now: now)
        } else {
            rows.forEach { $0.refreshTime(now: now) }
        }
    }

    private func row(_ index: Int) -> HistoryListRow? { rows.first { $0.index == index } }

    /// Bring the row into view, with its day label when it opens a group;
    /// the newest scrolls the list to the top.
    private func reveal(_ index: Int) {
        guard let row = row(index), let document = scroll.documentView else { return }
        layoutSubtreeIfNeeded()
        if index == 0 { scrollTo(y: 0); return }
        var rect = document.convert(row.bounds, from: row)
        if let at = stack.arrangedSubviews.firstIndex(of: row), at > 0, let label = stack.arrangedSubviews[at - 1] as? DayLabelView {
            rect = rect.union(document.convert(label.bounds, from: label))
        }
        document.scrollToVisible(rect.insetBy(dx: 0, dy: -PaneLayout.listPadding / 2))
    }

    private func scrollTo(y: CGFloat) {
        guard let document = scroll.documentView else { return }
        layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(0, y), maxY).rounded()))
        scroll.reflectScrolledClipView(clip)
    }
}
