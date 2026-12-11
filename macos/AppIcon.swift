import AppKit

// The frontmost app, its icon and its name: the pill's bar colours come from
// that icon (IconPalette), and History/Stats show it. AppKit, so not selftested;
// `Xhisper appicon BUNDLE_ID` checks it on real icons without a window.

enum AppIcon {
    /// The running app's icon, else the installed app's, else nil.
    static func image(bundleID: String) -> NSImage? {
        if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .lazy.compactMap({ $0.icon }).first {
            return icon
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// The running app's name, else the installed bundle's display name without ".app".
    static func name(bundleID: String) -> String? {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .lazy.compactMap({ $0.localizedName }).first {
            return name
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        var shown = FileManager.default.displayName(atPath: url.path)
        if shown.hasSuffix(".app") { shown.removeLast(4) }
        return shown.isEmpty ? nil : shown
    }

    /// nil when there is no frontmost app, it has no bundle id, or it is us.
    static func frontmost(excluding ownBundleID: String) -> (bundleID: String, pid: pid_t)? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier, id != ownBundleID else { return nil }
        return (id, app.processIdentifier)
    }
}

/// The icon stretched into IconPalette's 34 x 24 straight RGBA pixels.
func iconPixels(_ image: NSImage) -> [UInt8]? {
    let w = IconPalette.sampleWidth, h = IconPalette.sampleHeight
    var rect = NSRect(x: 0, y: 0, width: w, height: h)
    guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    return drawn ? IconPalette.straight(premultiplied: pixels) : nil
}

/// `Xhisper appicon BUNDLE_ID`: name (or bundle id) on line 1, the 17 bar
/// colours or `ink` on line 2. No window, no pid file.
enum AppIconCommand {
    static func main(_ args: [String]) -> Int32 {
        guard let id = args.first, !id.isEmpty else {
            FileHandle.standardError.write(Data("usage: Xhisper appicon BUNDLE_ID\n".utf8))
            return 2
        }
        guard let image = AppIcon.image(bundleID: id) else {
            FileHandle.standardError.write(Data("no icon for \(id)\n".utf8))
            return 1
        }
        print(AppIcon.name(bundleID: id) ?? id)
        if let pixels = iconPixels(image), let colors = IconPalette.sample(rgba: pixels) {
            print(colors.map { String(format: "#%02X%02X%02X", Int($0.r), Int($0.g), Int($0.b)) }
                .joined(separator: " "))
        } else {
            print("ink")
        }
        return 0
    }
}
