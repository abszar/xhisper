import Foundation

// The pill's bar colours taken from the frontmost app's icon (spec
// 2026-12-11, "Colour sampling"). Pure, Foundation only, so `make check`
// can selftest it; Overlay.swift feeds it the icon's pixels.

enum IconPalette {
    struct RGB: Equatable {
        var r, g, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }

    static let ink = RGB(237, 232, 217)
    static let coral = RGB(232, 115, 102)
    static let columns = 17, sampleWidth = 34, sampleHeight = 24

    static let minAlpha: UInt8 = 200
    static let minSaturation = 0.3
    static let minMax = 70.0
    static let minVividShare = 0.12
    static let minValidColumns = 5
    static let liftLuminance = 0.6
    static let inkShare = 0.08

    /// 17 bar colours, left to right, from the icon drawn into 34 x 24 straight
    /// RGBA pixels (row-major). nil: too few coloured columns, keep ink bars.
    static func sample(rgba: [UInt8]) -> [RGB]? {
        guard rgba.count == sampleWidth * sampleHeight * 4 else { return nil }
        let colWidth = sampleWidth / columns
        var found: [RGB?] = []
        for c in 0..<columns {
            var bins = Array(repeating: (r: 0.0, g: 0.0, b: 0.0, w: 0.0), count: 12)
            var seen = 0, vivid = 0
            for y in 0..<sampleHeight {
                for x in (c * colWidth)..<((c + 1) * colWidth) {
                    let i = (y * sampleWidth + x) * 4
                    guard rgba[i + 3] >= minAlpha else { continue }
                    seen += 1
                    let r = Double(rgba[i]), g = Double(rgba[i + 1]), b = Double(rgba[i + 2])
                    let mx = max(r, g, b), mn = min(r, g, b)
                    let sat = mx > 0 ? (mx - mn) / mx : 0
                    guard sat >= minSaturation, mx >= minMax else { continue }
                    vivid += 1
                    let d = mx - mn
                    let h: Double
                    if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
                    else if mx == g { h = (b - r) / d + 2 }
                    else { h = (r - g) / d + 4 }
                    let bin = Int((((h + 6).truncatingRemainder(dividingBy: 6)) * 2).rounded(.down)) % 12
                    let w = sat * mx / 255
                    bins[bin].r += r * w; bins[bin].g += g * w; bins[bin].b += b * w; bins[bin].w += w
                }
            }
            var best = 0
            for k in 1..<12 where bins[k].w > bins[best].w { best = k }
            let valid = seen > 0 && Double(vivid) / Double(seen) > minVividShare
            if valid {
                let bin = bins[best]
                found.append(RGB(bin.r / bin.w, bin.g / bin.w, bin.b / bin.w))
            } else {
                found.append(nil)
            }
        }
        guard found.compactMap({ $0 }).count >= minValidColumns else { return nil }

        let filled: [RGB] = (0..<columns).map { c in
            if let own = found[c] { return own }
            for dist in 1..<columns {
                if c - dist >= 0, let left = found[c - dist] { return left }
                if c + dist < columns, let right = found[c + dist] { return right }
            }
            return ink  // unreachable: at least 5 columns are valid
        }

        return (0..<columns).map { c in
            let a = filled[max(c - 1, 0)], m = filled[c], z = filled[min(c + 1, columns - 1)]
            var col = RGB((a.r + 2 * m.r + z.r) / 4, (a.g + 2 * m.g + z.g) / 4, (a.b + 2 * m.b + z.b) / 4)
            let lum = (0.299 * col.r + 0.587 * col.g + 0.114 * col.b) / 255
            if lum < liftLuminance {
                let t = (liftLuminance - lum) / (1 - lum)
                col = RGB(col.r + (255 - col.r) * t, col.g + (255 - col.g) * t, col.b + (255 - col.b) * t)
            }
            return RGB(((1 - inkShare) * col.r + inkShare * ink.r).rounded(),
                       ((1 - inkShare) * col.g + inkShare * ink.g).rounded(),
                       ((1 - inkShare) * col.b + inkShare * ink.b).rounded())
        }
    }

    /// CoreGraphics bitmaps are premultiplied; the sampler wants straight alpha.
    static func straight(premultiplied p: [UInt8]) -> [UInt8] {
        var out = p
        var i = 0
        while i + 3 < p.count {
            let a = Double(p[i + 3])
            for k in 0..<3 {
                out[i + k] = a == 0 ? 0 : UInt8(min(255, (Double(p[i + k]) * 255 / a).rounded()))
            }
            i += 4
        }
        return out
    }

    /// a at t <= 0 and b at t >= 1 exactly (Failed must be the exact coral).
    static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        if t <= 0 { return a }
        if t >= 1 { return b }
        return RGB(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    /// One bar's colour: ink, toward the app's colour (crossfading on an app
    /// switch) by paletteMix, then toward coral by coralMix.
    static func barColor(from: RGB, to: RGB, progress: Double, paletteMix: Double, coralMix: Double) -> RGB {
        mix(mix(ink, mix(from, to, progress), paletteMix), coral, coralMix)
    }
}
