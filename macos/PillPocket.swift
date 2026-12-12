import CoreGraphics
import Foundation

// The pill's pocket: a tab that rises over the bars and holds the frontmost
// app's icon (spec 2026-12-11). Pure geometry and decisions, no AppKit, so
// `make check` can selftest it. Pill coordinates, y down: the pocket is at
// negative y, above the capsule.

enum PillPocket {
    /// The capsule plus the pocket risen `rise` above it, as one shape: round
    /// top corners and concave fillets where it meets the capsule.
    static func outline(rise: CGFloat, width: CGFloat = PillLayout.width) -> CGPath {
        let h = PillLayout.height, r = h / 2
        guard rise >= PillLayout.pocketMinRise else {
            return CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
        }
        let rt = min(PillLayout.pocketTopRadius, rise * PillLayout.pocketTopRatio)
        let rf = min(PillLayout.pocketFillet, rise * PillLayout.pocketFilletRatio)
        let l = PillLayout.pocketCentreX - PillLayout.pocketWidth / 2
        let rx = PillLayout.pocketCentreX + PillLayout.pocketWidth / 2
        let y = -rise
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: l - rf, y: 0))
        p.addArc(tangent1End: CGPoint(x: l, y: 0), tangent2End: CGPoint(x: l, y: -rf), radius: rf)
        p.addLine(to: CGPoint(x: l, y: y + rt))
        p.addArc(tangent1End: CGPoint(x: l, y: y), tangent2End: CGPoint(x: l + rt, y: y), radius: rt)
        p.addLine(to: CGPoint(x: rx - rt, y: y))
        p.addArc(tangent1End: CGPoint(x: rx, y: y), tangent2End: CGPoint(x: rx, y: y + rt), radius: rt)
        p.addLine(to: CGPoint(x: rx, y: -rf))
        p.addArc(tangent1End: CGPoint(x: rx, y: 0), tangent2End: CGPoint(x: rx + rf, y: 0), radius: rf)
        p.addLine(to: CGPoint(x: width - r, y: 0))
        p.addArc(tangent1End: CGPoint(x: width, y: 0), tangent2End: CGPoint(x: width, y: r), radius: r)
        p.addArc(tangent1End: CGPoint(x: width, y: h), tangent2End: CGPoint(x: width - r, y: h), radius: r)
        p.addLine(to: CGPoint(x: r, y: h))
        p.addArc(tangent1End: CGPoint(x: 0, y: h), tangent2End: CGPoint(x: 0, y: r), radius: r)
        p.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: r, y: 0), radius: r)
        p.closeSubpath()
        return p
    }

    /// The icon, 22 x 22 on the pocket's centre line, top at 2 - rise, scaled
    /// about its centre.
    static func iconRect(rise: CGFloat, scale: CGFloat = 1) -> CGRect {
        let s = PillLayout.iconSize
        let rect = CGRect(x: PillLayout.pocketCentreX - s / 2, y: PillLayout.iconTop - rise, width: s, height: s)
        guard scale != 1 else { return rect }
        let inset = s * (1 - scale) / 2
        return rect.insetBy(dx: inset, dy: inset)
    }

    /// Fades in over the last 16 of the rise.
    static func iconAlpha(rise: CGFloat) -> CGFloat {
        min(max((rise - PillLayout.iconFadeFrom) / PillLayout.iconFadeSpan, 0), 1)
    }

    /// pill-app-icon / pill-app-colors: on unless set to something else than true.
    static func enabled(_ value: String?) -> Bool {
        guard let value = value, !value.isEmpty else { return true }
        return value == "true"
    }

    /// Every dictation state has the pocket and the app colours; the Learned
    /// notice has neither, nor has a fresh Copied pill (the text did not land
    /// in that app).
    static func shows(state: String) -> Bool { state != "learned" && state != "copied" }

    /// The bundle id to switch the icon to, nil = keep the current one: no
    /// frontmost app, Xhisper itself, or the same app.
    static func nextApp(current: String?, front: String?, own: String) -> String? {
        guard let front = front, !front.isEmpty, front != own, front != current else { return nil }
        return front
    }
}
