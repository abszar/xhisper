import AppKit

// The History window's Stats tab (spec "Stats tab"). It fills the card between
// the header and the footer: a headline, the day waveform and three figures
// on the left; where you dictate, what xhisper did and the languages on the
// right; or the empty state. Every string comes from StatsFormat and every
// bar from StatsChart (selftested); this file only places them. Shorter than
// its content, the tab scrolls.

final class StatsView: NSView {
    private let empty = EmptyStateView()
    private let scroll = NSScrollView()
    private let content = StatsContentView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScroller = OverlayScroller()
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.documentView = content
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // Nothing shows until the first load has landed (no empty-state flash).
        scroll.isHidden = true
        empty.isHidden = true
        for v in [scroll, empty] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            empty.topAnchor.constraint(equalTo: topAnchor),
            empty.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.leadingAnchor.constraint(equalTo: leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// One range's numbers, or the empty state when the range has no line
    /// (its line says "Stats are off" when `statsOn` is false). The range
    /// control in the header stays either way.
    func show(_ summary: StatsSummary, typingWPM: Int, statsOn: Bool) {
        if summary.isEmpty {
            empty.set(title: StatsFormat.emptyTitle(range: summary.range), body: StatsFormat.emptyBody(statsOn: statsOn))
            empty.isHidden = false
            scroll.isHidden = true
            content.hideTip(animated: false)
            return
        }
        empty.isHidden = true
        scroll.isHidden = false
        content.show(summary, typingWPM: typingWPM)
        needsLayout = true
        // A live reload under a resting pointer: the tip comes back on the bar
        // under it. Only on screen (never in a --snapshot PNG).
        if window?.isVisible == true, !isHiddenOrHasHiddenAncestor {
            layoutSubtreeIfNeeded()
            content.rehover()
        }
    }

    override func layout() {
        super.layout()
        let width = scroll.contentSize.width
        guard width > 0 else { return }
        let height = max(content.arrange(width: width), scroll.contentSize.height)
        if content.frame.size != NSSize(width: width, height: height) {
            content.frame = NSRect(x: 0, y: 0, width: width, height: height)
        }
    }
}

/// The scrolled content, laid out by hand (`arrange`): padding 18 20, two
/// columns 28 apart, left 1.12 : right 1.
private final class StatsContentView: NSView {
    override var isFlipped: Bool { true }

    private let headline = HistoryStyle.label("", HistoryStyle.font(19, .semibold), HistoryStyle.inkPrimary)
    private let sub = NSTextField(wrappingLabelWithString: "")
    private let chart = StatsChartView()
    private let axisFrom = HistoryStyle.label("", HistoryStyle.font(11), HistoryStyle.inkSecondary)
    private let axisTo = HistoryStyle.label("", HistoryStyle.font(11), HistoryStyle.inkSecondary)
    private let figuresLine = StatsContentView.rule()
    private var figures: [(value: NSTextField, caption: NSTextField)] = []
    private var figureLines: [NSView] = []
    /// Right column blocks, rebuilt on every show; empty ones are left out.
    private var blocks: [StatsBlock] = []
    private let tip = StatsTipView()
    private var summary: StatsSummary?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 720, height: 400))
        sub.isSelectable = false
        for i in 0..<3 {
            let value = HistoryStyle.label("", .monospacedDigitSystemFont(ofSize: 17, weight: .semibold), HistoryStyle.inkPrimary)
            let caption = HistoryStyle.label("", HistoryStyle.font(11), HistoryStyle.inkSecondary)
            figures.append((value, caption))
            addSubview(value)
            addSubview(caption)
            if i > 0 { let l = StatsContentView.rule(); figureLines.append(l); addSubview(l) }
        }
        axisTo.alignment = .right
        for v in [headline, sub, chart, axisFrom, axisTo, figuresLine] as [NSView] { addSubview(v) }
        addSubview(tip)  // last: above everything
        chart.onHover = { [unowned self] index, bar in self.hover(index, bar: bar) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A 1 pt line (white 6 %), placed by `arrange`.
    private static func rule() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = HistoryStyle.separator.cgColor
        return v
    }

    func show(_ s: StatsSummary, typingWPM: Int) {
        summary = s
        hideTip(animated: false)
        headline.stringValue = StatsFormat.headline(words: s.words, range: s.range, weeks: s.weeks)
        sub.attributedStringValue = HistoryStyle.text(StatsFormat.subline(seconds: s.seconds, words: s.words, typingWPM: typingWPM),
                                                      font: HistoryStyle.font(12), color: HistoryStyle.inkLabel, lineHeight: 17)
        chart.set(s.buckets)
        chart.setAccessibilityLabel(StatsFormat.chartLabel(s))
        let axis = StatsFormat.axis(s.buckets, range: s.range)
        axisFrom.stringValue = axis.from
        axisTo.stringValue = axis.to
        for (f, view) in zip(StatsFormat.figures(s), figures) {
            view.value.stringValue = f.value
            view.caption.stringValue = f.label
        }
        blocks.forEach { $0.removeFromSuperview() }
        blocks = []
        if !s.apps.isEmpty { blocks.append(AppsBlock(s.apps)) }
        let did = StatsFormat.did(trimmed: s.trimmed, learned: s.learned, silent: s.silent, failed: s.failed)
        if !did.isEmpty { blocks.append(DidBlock(did)) }
        if !s.languages.isEmpty { blocks.append(LanguagesBlock(s.languages)) }
        for b in blocks { addSubview(b, positioned: .below, relativeTo: tip) }
    }

    /// Place everything for `width`; returns the height it needs.
    @discardableResult
    func arrange(width: CGFloat) -> CGFloat {
        let pad: CGFloat = 20, top: CGFloat = 18, gutter: CGFloat = 28
        let leftW = ((width - pad * 2 - gutter) * 1.12 / 2.12).rounded()
        let rightX = pad + leftW + gutter, rightW = width - pad - rightX

        var y = top
        let h1 = size(headline, leftW).height
        headline.frame = NSRect(x: pad, y: y, width: leftW, height: h1)
        y += h1 + 5
        let h2 = size(sub, leftW).height
        sub.frame = NSRect(x: pad, y: y, width: leftW, height: h2)
        y += h2 + 14
        chart.frame = NSRect(x: pad, y: y, width: leftW, height: StatsChart.height)
        y += StatsChart.height + 4
        let ha = size(axisFrom, leftW).height
        axisFrom.frame = NSRect(x: pad, y: y, width: leftW / 2, height: ha)
        axisTo.frame = NSRect(x: pad + leftW / 2, y: y, width: leftW / 2, height: ha)
        y += ha + 16
        figuresLine.frame = NSRect(x: pad, y: y, width: leftW, height: 1)
        y += 1 + 12
        let column = leftW / 3
        var figH: CGFloat = 0
        for (i, f) in figures.enumerated() {
            let x = pad + CGFloat(i) * column + (i > 0 ? 14 : 0), w = column - (i > 0 ? 14 : 0)
            let hv = size(f.value, w).height, hc = size(f.caption, w).height
            f.value.frame = NSRect(x: x, y: y, width: w, height: hv)
            f.caption.frame = NSRect(x: x, y: y + hv, width: w, height: hc)
            figH = max(figH, hv + hc)
        }
        for (i, l) in figureLines.enumerated() {
            l.frame = NSRect(x: pad + CGFloat(i + 1) * column, y: y, width: 1, height: figH)
        }
        let leftBottom = y + figH

        var ry = top
        for (i, b) in blocks.enumerated() {
            if i > 0 { ry += 24 }
            let h = b.arrange(width: rightW)
            b.frame = NSRect(x: rightX, y: ry, width: rightW, height: h)
            ry += h
        }
        return max(leftBottom, ry) + top
    }

    // MARK: Hover tip

    /// The tip above the hovered bar: 6 over its top, its centre kept 110
    /// from the card's sides, fading in 80 ms.
    private func hover(_ index: Int?, bar: CGRect) {
        guard let s = summary, let i = index, s.buckets.indices.contains(i) else { hideTip(animated: true); return }
        let b = s.buckets[i]
        tip.set(title: StatsFormat.bucketLabel(b), detail: StatsFormat.tipDetail(b))
        let size = tip.fittingSize
        let barTop = chart.frame.minY + bar.minY
        let centre = min(max(chart.frame.minX + bar.midX, 110), max(110, bounds.width - 110))
        tip.frame = NSRect(x: (centre - size.width / 2).rounded(), y: (barTop - 6 - size.height).rounded(),
                           width: size.width, height: size.height)
        tip.fade(in: true, animated: true)
    }

    func hideTip(animated: Bool) {
        tip.fade(in: false, animated: animated)
        if !animated { chart.clearHover() }
    }

    func rehover() { chart.rehover() }
}

/// The size `field` takes at `width` (wrapping fields wrap there).
private func size(_ field: NSTextField, _ width: CGFloat) -> NSSize {
    let s = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)) ?? .zero
    return NSSize(width: min(width, ceil(s.width)), height: ceil(s.height))
}

/// The waveform: one centre-aligned bar per bucket, a layer each, so a hover
/// fades one bar's opacity (80 ms) without redrawing the rest.
private final class StatsChartView: NSView {
    override var isFlipped: Bool { true }
    /// The bar under the pointer, and its rect (own coordinates); nil, .zero when none.
    var onHover: ((Int?, CGRect) -> Void)?
    private var buckets: [StatsBucket] = []
    private var bars: [CALayer] = []
    private var busiest = 0
    private var hovered: Int?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        // Hover only: it never takes the keys or the focus.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ new: [StatsBucket]) {
        buckets = new
        busiest = new.map { $0.words }.max() ?? 0
        hovered = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bars.forEach { $0.removeFromSuperlayer() }
        bars = new.map { _ in
            let l = CALayer()
            l.backgroundColor = HistoryStyle.inkPrimary.cgColor
            layer?.addSublayer(l)
            return l
        }
        CATransaction.commit()
        needsLayout = true
    }

    /// Hover what the pointer rests on now: `set` forgets the hover, and a
    /// live reload must not take the tip away under a still pointer.
    func rehover() {
        guard let window = window else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHover(visibleRect.contains(p) ? StatsChart.column(at: p.x, count: buckets.count, width: bounds.width) : nil)
    }

    func clearHover() {
        guard hovered != nil else { return }
        hovered = nil
        paint(animated: false)
    }

    /// Bar `i`'s rect: words against the busiest day; an empty day a 4 pt dot.
    private func rect(_ i: Int) -> CGRect {
        let count = buckets.count
        let w = StatsChart.barWidth(count: count, width: bounds.width), gap = StatsChart.gap(count: count)
        let total = w * CGFloat(count) + gap * CGFloat(count - 1)
        let x = (bounds.width - total) / 2 + CGFloat(i) * (w + gap)
        if buckets[i].words == 0 {
            let d = StatsChart.minBar
            return CGRect(x: x + (w - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        }
        let h = StatsChart.barHeight(words: buckets[i].words, max: busiest)
        return CGRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, l) in bars.enumerated() {
            let r = rect(i)
            l.frame = r
            l.cornerRadius = min(4, r.width / 2, r.height / 2)
        }
        CATransaction.commit()
        paint(animated: false)
    }

    /// Today and the hovered bar full ink, the others 46 %, an empty day 30 %.
    private func paint(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated && !HistoryStyle.reduceMotion ? 0.08 : 0)
        CATransaction.setDisableActions(!animated || HistoryStyle.reduceMotion)
        for (i, l) in bars.enumerated() {
            l.opacity = Float(StatsChart.opacity(isLast: i == bars.count - 1, zero: buckets[i].words == 0, hovered: i == hovered))
        }
        CATransaction.commit()
    }

    override func mouseMoved(with event: NSEvent) { track(event) }
    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseExited(with event: NSEvent) { setHover(nil) }

    private func track(_ event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        setHover(StatsChart.column(at: x, count: buckets.count, width: bounds.width))
    }

    private func setHover(_ i: Int?) {
        guard i != hovered else { return }
        hovered = i
        paint(animated: true)
        onHover?(i, i.map(rect) ?? .zero)
    }
}

/// The bar's tip (surface 48,48,48, radius 8, padding 5 9, 11): the bar's
/// label in primary ink, then its numbers in secondary.
private final class StatsTipView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var shown = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = HistoryStyle.chipSurface.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = HistoryStyle.floatEdge.cgColor
        layer?.masksToBounds = false
        shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.35)
            s.shadowBlurRadius = 12
            s.shadowOffset = NSSize(width: 0, height: -4)
            return s
        }()
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        alphaValue = 0
        isHidden = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    // Pointer events go to the chart under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(title: String, detail: String) {
        let f = HistoryStyle.font(11)
        let s = NSMutableAttributedString(string: title + " ", attributes: [.font: f, .foregroundColor: HistoryStyle.inkPrimary])
        s.append(NSAttributedString(string: detail, attributes: [.font: f, .foregroundColor: HistoryStyle.inkSecondary]))
        label.attributedStringValue = s
    }

    func fade(in on: Bool, animated: Bool) {
        guard on != shown || !animated else { return }
        shown = on
        if on { isHidden = false }
        guard animated, !HistoryStyle.reduceMotion else {
            alphaValue = on ? 1 : 0
            isHidden = !on
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.08
            ctx.timingFunction = CAMediaTimingFunction(name: .linear)
            animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in
            guard let self = self, !self.shown else { return }
            self.isHidden = true
        })
    }
}

// MARK: Right column

/// A block of the right column: a title (12 semibold, 8 above its content).
private class StatsBlock: NSView {
    override var isFlipped: Bool { true }
    let title: NSTextField

    init(title text: String) {
        title = HistoryStyle.label(text, HistoryStyle.font(12, .semibold), HistoryStyle.inkPrimary)
        super.init(frame: .zero)
        addSubview(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Place the title, then the content under it; returns the block's height.
    func arrange(width: CGFloat) -> CGFloat {
        let h = size(title, width).height
        title.frame = NSRect(x: 0, y: 0, width: width, height: h)
        return h + 8 + arrangeContent(width: width, top: h + 8)
    }

    func arrangeContent(width: CGFloat, top: CGFloat) -> CGFloat { 0 }
}

/// "Where you dictate": rows 27 high, icon 20 | name 76 | bar | "58 %" (34),
/// 9 between; the bar 6 high against the top app, 6 at least, ink 80 %.
private final class AppsBlock: StatsBlock {
    private struct Row { let icon: NSView; let name: NSTextField; let track: NSView; let fill: NSView; let pct: NSTextField; let percent: Int }
    private var rows: [Row] = []

    init(_ shares: [StatsShare]) {
        super.init(title: StatsFormat.appsTitle)
        for share in shares {
            let icon: NSView
            if !share.key.isEmpty, let image = AppIconCache.image(share.key) {
                let v = PlainImageView()
                v.image = image
                v.imageScaling = .scaleProportionallyUpOrDown
                icon = v
            } else {
                icon = NSView()  // Other, or an app with no icon: a blank rounded square
                icon.wantsLayer = true
                icon.layer?.backgroundColor = HistoryStyle.white(0.08).cgColor
                icon.layer?.cornerRadius = 6
            }
            let name = HistoryStyle.label(StatsFormat.appName(share, name: { AppIcon.name(bundleID: $0) }),
                                          HistoryStyle.font(12), HistoryStyle.inkPrimary)
            name.lineBreakMode = .byTruncatingTail
            let track = NSView(), fill = NSView()
            track.wantsLayer = true
            track.layer?.backgroundColor = HistoryStyle.separator.cgColor
            track.layer?.cornerRadius = 3
            fill.wantsLayer = true
            fill.layer?.backgroundColor = HistoryStyle.inkPrimary.withAlphaComponent(0.8).cgColor
            fill.layer?.cornerRadius = 3
            track.addSubview(fill)
            let pct = HistoryStyle.label(StatsFormat.percent(share.percent), .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                                         HistoryStyle.inkLabel)
            pct.alignment = .right
            for v in [icon, name, track, pct] { addSubview(v) }
            rows.append(Row(icon: icon, name: name, track: track, fill: fill, pct: pct, percent: share.percent))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func arrangeContent(width: CGFloat, top: CGFloat) -> CGFloat {
        let rowH: CGFloat = 27, gap: CGFloat = 9
        let nameX = 20 + gap, trackX = nameX + 76 + gap, pctW: CGFloat = 34
        let trackW = max(0, width - trackX - gap - pctW)
        let topPercent = max(1, rows.first?.percent ?? 1)
        for (i, r) in rows.enumerated() {
            let y = top + CGFloat(i) * rowH
            r.icon.frame = NSRect(x: 0, y: y + (rowH - 20) / 2, width: 20, height: 20)
            let hn = size(r.name, 76).height
            r.name.frame = NSRect(x: nameX, y: y + ((rowH - hn) / 2).rounded(), width: 76, height: hn)
            r.track.frame = NSRect(x: trackX, y: y + (rowH - 6) / 2, width: trackW, height: 6)
            let fillW = min(trackW, max(6, trackW * CGFloat(r.percent) / CGFloat(topPercent)))
            r.fill.frame = NSRect(x: 0, y: 0, width: fillW, height: 6)
            let hp = size(r.pct, pctW).height
            r.pct.frame = NSRect(x: width - pctW, y: y + ((rowH - hp) / 2).rounded(), width: pctW, height: hp)
        }
        return CGFloat(rows.count) * rowH
    }
}

/// "What xhisper did": two columns (14 apart, rows 10 apart) of a value (14
/// semibold) and what it counts.
private final class DidBlock: StatsBlock {
    private var items: [NSTextField] = []

    init(_ figures: [StatsFigure]) {
        super.init(title: StatsFormat.didTitle)
        for f in figures {
            let s = NSMutableAttributedString(string: f.value, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold), .foregroundColor: HistoryStyle.inkPrimary])
            s.addAttribute(.kern, value: 6, range: NSRange(location: s.length - 1, length: 1))
            s.append(NSAttributedString(string: f.label, attributes: [.font: HistoryStyle.font(12), .foregroundColor: HistoryStyle.inkLabel]))
            let l = NSTextField(labelWithAttributedString: s)
            l.lineBreakMode = .byTruncatingTail
            items.append(l)
            addSubview(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func arrangeContent(width: CGFloat, top: CGFloat) -> CGFloat {
        let column = (width - 14) / 2
        var y = top, rowH: CGFloat = 0
        for (i, l) in items.enumerated() {
            if i % 2 == 0 && i > 0 { y += rowH + 10; rowH = 0 }
            let h = size(l, column).height
            l.frame = NSRect(x: i % 2 == 0 ? 0 : column + 14, y: y, width: column, height: h)
            rowH = max(rowH, h)
        }
        return y + rowH - top
    }
}

/// "Languages": one stacked bar (8 high, 2 between, radius 4, 6 at least) at
/// ink 100 %, 55 %, 28 %, 16 %, and its key 7 under it (swatch 8, 11).
private final class LanguagesBlock: StatsBlock {
    private static let inks: [CGFloat] = [1, 0.55, 0.28, 0.16]
    private var segments: [(view: NSView, percent: Int)] = []
    private var keys: [(swatch: NSView, label: NSTextField)] = []

    init(_ shares: [StatsShare]) {
        super.init(title: StatsFormat.languagesTitle)
        for (i, share) in shares.enumerated() {
            let ink = HistoryStyle.inkPrimary.withAlphaComponent(LanguagesBlock.inks[min(i, LanguagesBlock.inks.count - 1)])
            let seg = NSView(), swatch = NSView()
            seg.wantsLayer = true
            seg.layer?.backgroundColor = ink.cgColor
            seg.layer?.cornerRadius = 4
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = ink.cgColor
            swatch.layer?.cornerRadius = 2
            let label = HistoryStyle.label(StatsFormat.languageKey(share), .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                           HistoryStyle.inkLabel)
            for v in [seg, swatch, label] { addSubview(v) }
            segments.append((seg, share.percent))
            keys.append((swatch, label))
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func arrangeContent(width: CGFloat, top: CGFloat) -> CGFloat {
        // Widths by share, 6 at least; what the minimum adds comes off the widest.
        let room = width - 2 * CGFloat(max(0, segments.count - 1))
        var widths = segments.map { max(6, room * CGFloat($0.percent) / 100) }
        if let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] -= widths.reduce(0, +) - room
        }
        var x: CGFloat = 0
        for (i, s) in segments.enumerated() {
            s.view.frame = NSRect(x: x.rounded(), y: top, width: max(0, widths[i]).rounded(), height: 8)
            x += widths[i] + 2
        }
        // The key flows onto a second line if it must.
        var kx: CGFloat = 0, ky = top + 8 + 7, lineH: CGFloat = 0
        for k in keys {
            let s = size(k.label, width - 13)
            if kx > 0 && kx + 13 + s.width > width { kx = 0; ky += lineH + 4 }
            k.swatch.frame = NSRect(x: kx, y: ky + ((s.height - 8) / 2).rounded(), width: 8, height: 8)
            k.label.frame = NSRect(x: kx + 13, y: ky, width: s.width, height: s.height)
            lineH = max(lineH, s.height)
            kx += 13 + s.width + 14
        }
        return ky + lineH - top
    }
}
