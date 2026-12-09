import AppKit

/// Menu bar icon: the SF Symbol `radio` with a small badge for the playback state, drawn once per
/// state at 1x, 2x, and 3x into a template image so macOS renders pixel-sharp on Retina menu bars
/// and tints it automatically for light and dark appearances.
///
///     stopped  radio alone
///     playing  radio + play badge
///     paused   radio + pause badge
///     muted    radio + slash badge (playing or paused while the server is muted)
@MainActor
public enum MenuBarIcon {
    public enum Badge: String, CaseIterable, Sendable {
        case none, play, pause, mute
    }

    public static func badge(state: PlaybackState, muted: Bool) -> Badge {
        switch state {
        case .stopped: return .none
        case .playing: return muted ? .mute : .play
        case .paused: return muted ? .mute : .pause
        }
    }

    /// Fixed 20x18 pt canvas across all states so adjacent menu bar icons never shift on state change.
    public static let size = NSSize(width: 20, height: 18)
    static let scales: [CGFloat] = [1, 2, 3]

    private static var cache: [Badge: NSImage] = [:]

    public static func image(_ badge: Badge) -> NSImage {
        if let cached = cache[badge] { return cached }
        let made = render(badge)
        cache[badge] = made
        return made
    }

    /// PNG of the icon at 3x (60x54, black on transparent), used by `mpdbar-probe render-icons` and CI.
    public static func png(_ badge: Badge) -> Data? {
        guard let rep = renderRep(badge, scale: 3) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func render(_ badge: Badge) -> NSImage {
        let fallback = NSImage(systemSymbolName: "radio", accessibilityDescription: "MPD Bar") ?? NSImage()
        let image = NSImage(size: size)
        var added = 0
        for scale in scales {
            if let rep = renderRep(badge, scale: scale) {
                image.addRepresentation(rep)
                added += 1
            }
        }
        guard added > 0 else { return fallback }
        image.isTemplate = true
        return image
    }

    private static func renderRep(_ badge: Badge, scale: CGFloat) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.interpolationQuality = .high
        cg.scaleBy(x: scale, y: scale)

        // Base radio symbol, centered horizontally with safe top margin for the antenna.
        let config = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium)
        if let symbol = NSImage(systemSymbolName: "radio", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            let s = symbol.size
            let x = badge == .none ? (size.width - s.width) / 2 : max(0.5, (size.width - s.width) / 2 - 0.8)
            let y = (size.height - s.height) / 2
            symbol.draw(in: NSRect(x: x, y: y, width: s.width, height: s.height))
        }

        if badge != .none {
            // Positioned with >= 1.1 pt margin from canvas borders so anti-aliasing never clips.
            let c = CGPoint(x: size.width - 4.9, y: 4.9)
            let haloR: CGFloat = 4.9
            let discR: CGFloat = 3.8

            // Halo cutout separating badge from the radio frame.
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: CGRect(x: c.x - haloR, y: c.y - haloR, width: haloR * 2, height: haloR * 2))

            // Solid badge disc.
            cg.setBlendMode(.normal)
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillEllipse(in: CGRect(x: c.x - discR, y: c.y - discR, width: discR * 2, height: discR * 2))

            // State glyph punched out of the badge.
            cg.setBlendMode(.clear)
            switch badge {
            case .play:
                // Optically shifted +0.3 pt right so the triangle's centroid aligns with disc center.
                let p = CGMutablePath()
                p.move(to: CGPoint(x: c.x - 1.2, y: c.y - 1.95))
                p.addLine(to: CGPoint(x: c.x + 2.05, y: c.y))
                p.addLine(to: CGPoint(x: c.x - 1.2, y: c.y + 1.95))
                p.closeSubpath()
                cg.addPath(p)
                cg.fillPath()
            case .pause:
                let barW: CGFloat = 1.25
                let barH: CGFloat = 3.9
                let left = CGPath(roundedRect: CGRect(x: c.x - 1.8, y: c.y - barH / 2, width: barW, height: barH),
                                  cornerWidth: 0.35, cornerHeight: 0.35, transform: nil)
                let right = CGPath(roundedRect: CGRect(x: c.x + 0.55, y: c.y - barH / 2, width: barW, height: barH),
                                   cornerWidth: 0.35, cornerHeight: 0.35, transform: nil)
                cg.addPath(left)
                cg.addPath(right)
                cg.fillPath()
            case .mute:
                cg.setLineWidth(1.45)
                cg.setLineCap(.round)
                cg.move(to: CGPoint(x: c.x - 1.85, y: c.y + 1.85))
                cg.addLine(to: CGPoint(x: c.x + 1.85, y: c.y - 1.85))
                cg.strokePath()
            case .none:
                break
            }
            cg.setBlendMode(.normal)
        }

        NSGraphicsContext.restoreGraphicsState()
        rep.size = size
        return rep
    }
}

/// Generates the macOS application bundle icon (`AppIcon.icns` via `.iconset`), so MPD Bar displays
/// a proper native squircle icon in Finder, Spotlight, Login Items, and Menu Bar System Settings.
@MainActor
public enum AppIcon {
    static let specs: [(name: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    public static func writeIconset(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var rendered: [Int: Data] = [:]
        for spec in specs {
            let data: Data
            if let existing = rendered[spec.pixels] {
                data = existing
            } else {
                guard let png = png(pixels: spec.pixels) else {
                    throw NSError(domain: "MPDBar.AppIcon", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Cannot render \(spec.pixels)px app icon."])
                }
                rendered[spec.pixels] = png
                data = png
            }
            try data.write(to: dir.appendingPathComponent(spec.name))
        }
    }

    public static func png(pixels: Int) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.interpolationQuality = .high

        let s = CGFloat(pixels)
        // Apple HIG macOS icon grid: ~80.5% body inside 1024 canvas with continuous ~22.5% corner radius.
        let inset = s * 0.098
        let bodyRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let radius = bodyRect.width * 0.225
        let squircle = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)

        // Subtle ambient drop shadow for sizes >= 64 px.
        if pixels >= 64 {
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -s * 0.018),
                         blur: s * 0.045,
                         color: NSColor(calibratedWhite: 0, alpha: 0.30).cgColor)
            NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.20, alpha: 1).setFill()
            squircle.fill()
            cg.restoreGState()
        }

        // Clipped squircle background gradient (deep midnight slate -> rich indigo-teal).
        cg.saveGState()
        squircle.addClip()
        let cs = CGColorSpaceCreateDeviceRGB()
        let colors = [
            CGColor(colorSpace: cs, components: [0.08, 0.11, 0.19, 1.0])!,
            CGColor(colorSpace: cs, components: [0.13, 0.22, 0.36, 1.0])!,
            CGColor(colorSpace: cs, components: [0.18, 0.36, 0.52, 1.0])!,
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0]) {
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
                end: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
                options: [])
        }

        // Soft warm radial glow behind the radio dial.
        let glowColors = [
            CGColor(colorSpace: cs, components: [0.36, 0.68, 0.96, 0.24])!,
            CGColor(colorSpace: cs, components: [0.36, 0.68, 0.96, 0.0])!,
        ] as CFArray
        if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
            let center = CGPoint(x: bodyRect.midX, y: bodyRect.midY + s * 0.04)
            cg.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                  endCenter: center, endRadius: bodyRect.width * 0.52, options: [])
        }

        // Crisp white SF Symbol `radio.fill` centered inside the squircle.
        let symbolPoint = s * 0.43
        let symConfig = NSImage.SymbolConfiguration(pointSize: symbolPoint, weight: .medium)
            .applying(.init(hierarchicalColor: .white))
        if let raw = NSImage(systemSymbolName: "radio.fill", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "radio", accessibilityDescription: nil),
           let configured = raw.withSymbolConfiguration(symConfig) {
            let symSize = configured.size
            let drawRect = NSRect(
                x: bodyRect.midX - symSize.width / 2,
                y: bodyRect.midY - symSize.height / 2 + s * 0.01,
                width: symSize.width,
                height: symSize.height)
            configured.draw(in: drawRect)
        }

        // Subtle glass rim highlight around the squircle border.
        NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
        squircle.lineWidth = max(1.0, s * 0.012)
        squircle.stroke()
        cg.restoreGState()

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
