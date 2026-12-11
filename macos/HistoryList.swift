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

/// A label or row that can slide in (an arrival): its height runs from 0 to
/// its resting height, clipped, while its content fades in.
private protocol Arriving: NSView {
    func reveal(_ e: CGFloat)
    var contentAlpha: CGFloat { get set }
}

/// A day label (11, ink.secondary, padding 12 8 4; 4 on top for the first).
private final class DayLabelView: NSView, Arriving {
    let text: String
    private let label: NSTextField
    private var top: NSLayoutConstraint!
    private var height: NSLayoutConstraint!
    private(set) var isFirst: Bool

    init(_ text: String, first: Bool) {
        self.text = text
        isFirst = first
        label = HistoryStyle.label(text, HistoryStyle.font(11), HistoryStyle.inkSecondary)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        // A fixed height (top + label + 4) rather than a bottom constraint, so
        // an arrival can run it from 0.
        top = label.topAnchor.constraint(equalTo: topAnchor, constant: first ? 4 : 12)
        height = heightAnchor.constraint(equalToConstant: restingHeight)
        NSLayoutConstraint.activate([
            top, height,
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var restingHeight: CGFloat { top.constant + label.fittingSize.height + 4 }

    /// 4 on top when it is the list's first line, else 12.
    func setFirst(_ first: Bool) {
        isFirst = first
        setTopPadding(first ? 4 : 12)
    }

    /// The top padding, for a label that stops (or starts) being the first
    /// while new rows slide in above it.
    func setTopPadding(_ pad: CGFloat) {
        top.constant = pad
        height.constant = restingHeight
    }

    func reveal(_ e: CGFloat) {
        top.constant = isFirst ? 4 : 12
        height.constant = (restingHeight * e).rounded()
        layer?.masksToBounds = e < 1
    }

    var contentAlpha: CGFloat {
        get { label.alphaValue }
        set { label.alphaValue = newValue }
    }

    // A click between the rows does nothing (and does not drag the window).
    override var mouseDownCanMoveWindow: Bool { false }
}

/// One dictation: 34 high, radius 9, padding 0 8; icon 18 (an empty slot when
/// the app is unknown), the first line (12, one line, ellipsis; right to left
/// text right-aligned), the short time (11, ink.secondary), 9 between.
final class HistoryListRow: NSView {
    /// Its entry's index: an arrival on top shifts it.
    var index: Int
    private(set) var entry: HistoryEntry
    var onClick: (() -> Void)?
    private let icon = PlainImageView()
    private let text = HistoryStyle.label("", HistoryStyle.font(12), HistoryStyle.inkLabel)
    private let time = HistoryStyle.label("", .monospacedDigitSystemFont(ofSize: 11, weight: .regular), HistoryStyle.inkSecondary)
    private var hovered = false
    private(set) var selected = false
    /// Beside an edit: 40 %, no hover, no clicks.
    private(set) var dimmed = false
    private var height: NSLayoutConstraint!
    private var flashMotion: Tween?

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
        height = heightAnchor.constraint(equalToConstant: PaneLayout.rowHeight)
        NSLayoutConstraint.activate([
            height,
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

    /// The arrival flash: an arrivalHighlight fill under the content, fading
    /// out over 900 ms (curve out).
    func flash() {
        let fill = NSView()
        fill.wantsLayer = true
        fill.layer?.backgroundColor = HistoryStyle.arrivalHighlight.cgColor
        fill.layer?.cornerRadius = PaneLayout.rowRadius
        fill.layer?.cornerCurve = .continuous
        fill.frame = bounds
        fill.autoresizingMask = [.width, .height]
        addSubview(fill, positioned: .below, relativeTo: nil)
        flashMotion?.stop()
        flashMotion = Tween(duration: 0.9, curve: .out, step: { e in fill.alphaValue = 1 - e },
                            done: { [weak self] in fill.removeFromSuperview(); self?.flashMotion = nil })
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        // A dropped row stops its flash: its steps must not outlive the row.
        if superview == nil { flashMotion?.stop(); flashMotion = nil }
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

extension HistoryListRow: Arriving {
    func reveal(_ e: CGFloat) {
        height.constant = (PaneLayout.rowHeight * e).rounded()
        layer?.masksToBounds = e < 1
    }

    var contentAlpha: CGFloat {
        get { text.alphaValue }
        set { for v in [icon, text, time] as [NSView] { v.alphaValue = newValue } }
    }
}

/// The scrolling list: 274 wide (the controller sizes it), 8 padding, day
/// labels and rows built from `HistoryLayout.listItems`; `items` and the
/// stack's views always match one to one.
final class HistoryListView: NSView {
    /// A row was clicked: its entry index.
    var onSelect: ((Int) -> Void)?
    /// The list scrolled: whether it is now off the top.
    var onScroll: ((Bool) -> Void)?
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
    /// An arrival sliding in: its height motion, its content fade, and what
    /// they drive (finished at once when another change comes).
    private var heightMotion: Tween?
    private var fadeMotion: Tween?
    private var arriving: [Arriving] = []
    private var regrowing: DayLabelView?
    private var scrollMotion: Tween?

    var isScrolled: Bool { scroll.contentView.bounds.minY > 0.5 }
    /// An arrival is still sliding in: the next change waits for it.
    var inTransition: Bool { heightMotion != nil || fadeMotion != nil }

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
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView,
                                               queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.onScroll?(self.isScrolled)
        }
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
        finishTransition()
        let y = scroll.contentView.bounds.minY
        self.entries = entries
        self.selected = selected
        self.now = now
        items = HistoryLayout.listItems(entries, now: now)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = []
        for (n, item) in items.enumerated() {
            let view = makeView(item, first: n == 0)
            if let row = view as? HistoryListRow { rows.append(row) }
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * PaneLayout.listPadding).isActive = true
        }
        scrollTo(y: y)
    }

    /// `count` new dictations on top of `file` (newest first), the old rows
    /// past `keep` dropped (the file was trimmed). Only the new labels and
    /// rows are built. `animated`: each slides in (height 0 -> 34 in 220 ms,
    /// out; content fade 180 ms after 60; a flash fading over 900 ms), a
    /// `Today` label with them when the list had none. Scrolled down, the
    /// rows in view stay where they are.
    func insert(_ file: [HistoryEntry], count: Int, keep: Int, selected: Int, animated: Bool, now: Date) {
        finishTransition()
        let next = HistoryLayout.listItems(file, now: now)
        let positions = HistoryLayout.keptPositions(items, keep: keep)
        let kept = positions.map { n -> HistoryLayout.ListItem in
            if case let .entry(i) = items[n] { return .entry(i + count) } else { return items[n] }
        }
        guard items.count == stack.arrangedSubviews.count,
              let splice = HistoryLayout.arrivalSplice(kept: kept, next: next, count: count) else {
            show(file, selected: selected, now: now)  // the day changed meanwhile: regroup
            return
        }
        let anchor = isScrolled ? firstVisible() : nil
        let stays = Set(positions)
        for (n, view) in stack.arrangedSubviews.enumerated() where !stays.contains(n) { view.removeFromSuperview() }
        rows = rows.filter { $0.index < keep }
        rows.forEach { $0.index += count }
        if let d = dimmedExcept { dimmedExcept = d < keep ? d + count : nil }
        entries = file
        items = next
        self.selected = selected
        self.now = now

        var added: [NSView] = []
        for (k, item) in splice.insert.enumerated() {
            let view = makeView(item, first: false)
            stack.insertArrangedSubview(view, at: splice.at + k)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * PaneLayout.listPadding).isActive = true
            added.append(view)
        }
        let newRows = added.compactMap { $0 as? HistoryListRow }
        rows = newRows + rows
        rows.forEach { $0.setSelected($0.index == selected) }
        // Only the list's first line has 4 on top: a label that was first and
        // now sits under the new rows grows its padding with them.
        let first = stack.arrangedSubviews.first
        var regrow: (label: DayLabelView, from: CGFloat)?
        for case let label as DayLabelView in stack.arrangedSubviews where label.isFirst != (label === first) {
            if label.isFirst, !added.contains(label) { regrow = (label, 4) }
            label.setFirst(label === first)
        }
        rows.forEach { $0.refreshTime(now: now) }

        if let (view, y) = anchor { keepInPlace(view, was: y) }
        guard animated else { return }
        newRows.forEach { $0.flash() }
        guard !HistoryStyle.reduceMotion else { return }
        let views = added.compactMap { $0 as? Arriving }
        arriving = views
        regrowing = regrow?.label
        views.forEach { $0.reveal(0); $0.contentAlpha = 0 }
        regrow?.label.setTopPadding(4)
        heightMotion = Tween(duration: 0.22, curve: .out, step: { e in
            views.forEach { $0.reveal(e) }
            regrow?.label.setTopPadding(4 + 8 * e)
        }, done: { [weak self] in
            views.forEach { $0.reveal(1) }
            regrow?.label.setFirst(false)
            self?.heightMotion = nil
        })
        fadeMotion = Tween(duration: 0.18, delay: 0.06, curve: .out, step: { e in
            views.forEach { $0.contentAlpha = e }
        }, done: { [weak self] in self?.fadeMotion = nil })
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

    /// The "N new" chip's click: back to the newest, 200 ms std (at once with
    /// Reduce Motion).
    func scrollToTop() {
        let clip = scroll.contentView
        let from = clip.bounds.minY
        scrollMotion?.stop()
        scrollMotion = nil
        guard from > 0 else { return }
        guard !HistoryStyle.reduceMotion else { scrollTo(y: 0); return }
        scrollMotion = Tween(duration: 0.2, curve: .std, step: { [weak self] e in
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: (from * (1 - e)).rounded()))
            self?.scroll.reflectScrolledClipView(clip)
        }, done: { [weak self] in self?.scrollMotion = nil })
    }

    // MARK: Private

    private func makeView(_ item: HistoryLayout.ListItem, first: Bool) -> NSView {
        switch item {
        case let .day(text):
            return DayLabelView(text, first: first)
        case let .entry(i):
            let row = HistoryListRow(entry: entries[i], index: i, now: now)
            // Its index is looked up at the click: an arrival shifts it.
            row.onClick = { [unowned self, unowned row] in self.onSelect?(row.index) }
            row.setSelected(i == selected)
            if let keep = dimmedExcept, keep != i { row.setDimmed(true, duration: 0) }
            return row
        }
    }

    /// End a running arrival at its final state (another change is coming).
    private func finishTransition() {
        heightMotion?.stop()
        fadeMotion?.stop()
        heightMotion = nil
        fadeMotion = nil
        arriving.forEach { $0.reveal(1); $0.contentAlpha = 1 }
        arriving = []
        regrowing?.setFirst(regrowing === stack.arrangedSubviews.first)
        regrowing = nil
    }

    private func row(_ index: Int) -> HistoryListRow? { rows.first { $0.index == index } }

    /// The first label or row at least partly in view, and its top in the list.
    private func firstVisible() -> (NSView, CGFloat)? {
        guard let document = scroll.documentView else { return nil }
        layoutSubtreeIfNeeded()
        let top = scroll.contentView.bounds.minY
        for view in stack.arrangedSubviews {
            let r = document.convert(view.bounds, from: view)
            if r.maxY > top { return (view, r.minY) }
        }
        return nil
    }

    /// After rows landed above: scroll by as much as `view` moved down, so
    /// what was in view stays put.
    private func keepInPlace(_ view: NSView, was y: CGFloat) {
        guard let document = scroll.documentView else { return }
        layoutSubtreeIfNeeded()
        let top = scroll.contentView.bounds.minY
        guard view.superview != nil else { scrollTo(y: top); return }
        scrollTo(y: top + document.convert(view.bounds, from: view).minY - y)
    }

    /// Bring the row into view, with its day label when it opens a group;
    /// the newest scrolls the list to the top.
    private func reveal(_ index: Int) {
        guard let row = row(index), let document = scroll.documentView else { return }
        scrollMotion?.stop()
        scrollMotion = nil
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
