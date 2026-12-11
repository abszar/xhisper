import AppKit

// History window design tokens and animation helpers (HistoryStyle, Curve timing, Tween).

/// Design tokens (A9 §2 and §3). Dark only, sRGB.
enum HistoryStyle {
    static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }
    static func white(_ a: CGFloat) -> NSColor { NSColor(srgbRed: 1, green: 1, blue: 1, alpha: a) }

    static let surface = srgb(26, 26, 26, 0.90)
    static let edge = white(0.08)
    static let separator = white(0.06)
    static let inkPrimary = srgb(237, 232, 217)
    static let inkLabel = srgb(204, 199, 186, 0.90)
    static let inkSecondary = srgb(204, 199, 186, 0.62)
    static let focus = srgb(237, 232, 217, 0.60)
    static let keycap = white(0.08)
    static let closeFill: (rest: CGFloat, hover: CGFloat, pressed: CGFloat) = (0.08, 0.16, 0.24)
    static let iconFill: (rest: CGFloat, hover: CGFloat, pressed: CGFloat) = (0, 0.10, 0.18)
    static let ghostFill: (rest: CGFloat, hover: CGFloat, pressed: CGFloat) = (0.10, 0.18, 0.26)
    static let primary = srgb(237, 232, 217)
    static let primaryHover = srgb(248, 244, 233)
    static let primaryPressed = srgb(212, 207, 193)
    static let primaryInk = srgb(26, 26, 26)
    static let success = srgb(150, 200, 140)
    static let successFill = srgb(150, 200, 140, 0.14)
    static let fieldFill = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28)
    static let fieldBorder = srgb(237, 232, 217, 0.55)
    static let error = srgb(232, 115, 102)
    static let toastSurface = srgb(40, 40, 40, 0.98)
    static let chipSurface = srgb(48, 48, 48, 0.98)  // the "N new" chip (mockup)
    static let floatEdge = white(0.10)  // toast and floating chips
    static let chipFill: (rest: CGFloat, hover: CGFloat, pressed: CGFloat) = (0.10, 0.22, 0.30)
    static let learnedHighlight = srgb(237, 232, 217, 0.16)
    static let arrivalHighlight = srgb(237, 232, 217, 0.10)
    static let dim: CGFloat = 0.40
    static let radius: CGFloat = 19  // the pill's end radius
    static let entryLineHeight: CGFloat = 18

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    static func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        return l
    }

    static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }

    /// A fixed line height. AppKit puts the extra leading above the glyphs;
    /// CSS splits it, so the glyphs are lifted (`baselineOffset`) by half of it.
    static func paragraph(lineHeight: CGFloat, alignment: NSTextAlignment = .natural,
                          direction: NSWritingDirection = .natural) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        p.alignment = alignment
        p.baseWritingDirection = direction
        return p
    }

    static func lift(_ font: NSFont, lineHeight: CGFloat) -> CGFloat {
        max(0, (lineHeight - (font.ascender - font.descender)) / 2)
    }

    /// Text with a fixed line height (see `paragraph`).
    static func text(_ s: String, font: NSFont, color: NSColor, lineHeight: CGFloat,
                     alignment: NSTextAlignment = .natural) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color,
                                                   .paragraphStyle: paragraph(lineHeight: lineHeight, alignment: alignment),
                                                   .baselineOffset: lift(font, lineHeight: lineHeight)])
    }

    /// An entry as the list shows it (A9 "Lists", "RTL"): 13 / 18 ink.primary,
    /// list lines with the bullet (ink.secondary) in a 16 pt hanging column,
    /// the writing direction of the whole entry from its first strong character.
    static func entry(_ text: String) -> NSAttributedString {
        let f = font(13)
        let direction: NSWritingDirection = HistoryStore.isRightToLeft(text) ? .rightToLeft : .leftToRight
        let lines = HistoryStore.displayLines(text)
        let out = NSMutableAttributedString()
        for (i, line) in lines.enumerated() {
            let p = paragraph(lineHeight: entryLineHeight, direction: direction)
            if line.bullet != nil {
                p.headIndent = 16
                p.tabStops = [NSTextTab(textAlignment: .natural, location: 16)]
                p.defaultTabInterval = 16
            }
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: inkPrimary, .paragraphStyle: p,
                                                        .baselineOffset: lift(f, lineHeight: entryLineHeight)]
            if let bullet = line.bullet {
                attrs[.foregroundColor] = inkSecondary
                out.append(NSAttributedString(string: bullet + "\t", attributes: attrs))
                attrs[.foregroundColor] = inkPrimary
            }
            out.append(NSAttributedString(string: line.text + (i < lines.count - 1 ? "\n" : ""), attributes: attrs))
        }
        return out
    }

    /// Straight sRGB interpolation, for fills crossfading inside a Tween.
    static func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return t < 0.5 ? a : b }
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        return NSColor(srgbRed: m(a.redComponent, b.redComponent), green: m(a.greenComponent, b.greenComponent),
                       blue: m(a.blueComponent, b.blueComponent), alpha: m(a.alphaComponent, b.alphaComponent))
    }

    /// Set a layer's fill, animated from what is on screen when `duration` > 0.
    static func setFill(_ layer: CALayer?, _ color: NSColor, duration: Double, curve: Curve = .linear) {
        guard let l = layer else { return }
        l.removeAnimation(forKey: "fill")
        if duration > 0 {
            let a = CABasicAnimation(keyPath: "backgroundColor")
            a.fromValue = l.presentation()?.backgroundColor ?? l.backgroundColor
            a.toValue = color.cgColor
            a.duration = duration
            a.timingFunction = curve.timing
            l.add(a, forKey: "fill")
        }
        l.backgroundColor = color.cgColor
    }

    /// A 1 pt separator line (white 0.06).
    static func line() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = separator.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    /// A stretchable rounded-rect mask for the blur view: a behind-window
    /// blur does not always honour its layer's corner radius.
    static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    /// The keyboard focus ring (2 pt, ink.primary 0.6, 1 pt off the control),
    /// as a layer around `rect` of the control's own layer.
    static func focusRing(around rect: CGRect, radius: CGFloat) -> CALayer {
        let ring = CALayer()
        ring.frame = rect.insetBy(dx: -3, dy: -3)
        ring.cornerRadius = radius + 3
        ring.borderWidth = 2
        ring.borderColor = focus.cgColor
        ring.isHidden = true
        return ring
    }
}

extension Curve {
    var timing: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
    }
}

/// One animation driven by a timer in the common modes (so it keeps running
/// during drags and menu tracking). `step` gets the eased progress 0...1.
final class Tween {
    private var timer: Timer?

    init(duration: Double, delay: Double = 0, curve: Curve,
         step: @escaping (CGFloat) -> Void, done: (() -> Void)? = nil) {
        let start = CACurrentMediaTime() + delay
        step(0)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { timer in
            let p = (CACurrentMediaTime() - start) / duration
            guard p >= 0 else { return }  // still in the delay
            step(CGFloat(curve(p)))
            if p >= 1 { timer.invalidate(); done?() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }
}
