import AppKit
import DeskmatesCore

/// Draws the 1200x675 daily recap card: studio snapshot, four big numbers, the chosen
/// characters and a small Deskmates mark. Free Mode adds a watermark over the snapshot.
@MainActor
struct RecapRenderer {
    static let size = (width: 1200, height: 675)

    var summary: RecapSummary
    var stats: [Deskmates.Agent: DayStats]
    var date: Date
    /// Studio scene at 1 px per scene pixel (192x108).
    var snapshot: CGImage?
    /// Chosen character per agent: its idle frame and name.
    var characters: [Deskmates.Agent: (frame: CGImage?, name: String)]
    var watermark: Bool

    /// Black card, paper text, figure glyphs in the chosen tint (same look as the app).
    @MainActor
    private enum Palette {
        static var theme: ThemePalette { Theme.shared.palette }
        static var background: NSColor { theme.nsInk }
        static var tile: NSColor { theme.nsDeep.withAlphaComponent(0.92) }
        static var text: NSColor { theme.nsPaper }
        static var secondary: NSColor { NSColor(white: 0.62, alpha: 1) }
        static var accents: [NSColor] { Array(repeating: theme.nsAccent, count: 4) }
    }

    private static func serif(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .regular)
        return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    func render() -> NSBitmapImageRep? {
        let W = Self.size.width, H = Self.size.height
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: W, height: H) // 1 point = 1 pixel
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .none
        defer { NSGraphicsContext.restoreGraphicsState() }

        Palette.background.setFill()
        NSRect(x: 0, y: 0, width: W, height: H).fill()
        // A laurel in glyphs, faint, behind the lower right.
        if let laurel = FigureLibrary.shared.ascii(.laurel, palette: Palette.theme, points: 420) {
            NSImage(cgImage: laurel, size: NSSize(width: 420, height: 420))
                .draw(in: NSRect(x: 760, y: -40, width: 420, height: 420), from: .zero, operation: .sourceOver, fraction: 0.5)
        }

        drawHeader()
        drawSnapshot(NSRect(x: 48, y: 112, width: 576, height: 324))
        let tileW: CGFloat = 228, tileH: CGFloat = 150, gap: CGFloat = 24
        for (index, tile) in summary.tiles.prefix(4).enumerated() {
            let x = 672 + CGFloat(index % 2) * (tileW + gap)
            let y = 112 + CGFloat(index / 2) * (tileH + gap)
            drawTile(tile, accent: Palette.accents[index], in: NSRect(x: x, y: y, width: tileW, height: tileH))
        }
        drawCharacters(top: 476)
        drawMark()
        return rep
    }

    // MARK: - Pieces (rects are given top-left, like the layout above)

    /// Converts a top-left rect to AppKit's bottom-left space.
    private func flip(_ r: NSRect) -> NSRect {
        NSRect(x: r.minX, y: CGFloat(Self.size.height) - r.maxY, width: r.width, height: r.height)
    }

    private func text(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular,
                      color: NSColor = Palette.text, monospacedDigits: Bool = false) -> NSAttributedString {
        let font = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }

    /// Draws text with its top-left corner at (x, y), or its top-right corner when `alignRight`.
    @discardableResult
    private func draw(_ string: NSAttributedString, x: CGFloat, y: CGFloat, alignRight: Bool = false) -> NSSize {
        let size = string.size()
        let left = alignRight ? x - size.width : x
        string.draw(at: NSPoint(x: left, y: CGFloat(Self.size.height) - y - size.height))
        return size
    }

    private func drawHeader() {
        draw(NSAttributedString(string: String(localized: "My day with the agents"),
                                attributes: [.font: Self.serif(42), .foregroundColor: Palette.text]), x: 48, y: 34)
        let formatter = DateFormatter()
        // The card is in English, so the date is too, whatever the Mac's region.
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy") // "Wednesday, 2 December 2026"
        let day = formatter.string(from: date)
        draw(text(day, size: 20, weight: .medium, color: Palette.secondary), x: 1152, y: 52, alignRight: true)
    }

    private func drawSnapshot(_ rect: NSRect) {
        let frame = flip(rect)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: frame, xRadius: 14, yRadius: 14).addClip()
        Palette.tile.setFill()
        frame.fill()
        if let snapshot {
            NSImage(cgImage: snapshot, size: NSSize(width: snapshot.width, height: snapshot.height))
                .draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard watermark else { return }
        let label = text(String(localized: "Made with Deskmates Free"), size: 15, weight: .semibold)
        let size = label.size()
        let pill = NSRect(x: rect.maxX - size.width - 36, y: rect.maxY - size.height - 28,
                          width: size.width + 24, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: flip(pill), xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        draw(label, x: pill.minX + 12, y: pill.minY + 6)
    }

    private func drawTile(_ tile: RecapSummary.Tile, accent: NSColor, in rect: NSRect) {
        Palette.tile.setFill()
        NSBezierPath(roundedRect: flip(rect), xRadius: 14, yRadius: 14).fill()
        // Pixel-style accent block next to the title.
        accent.setFill()
        flip(NSRect(x: rect.minX + 20, y: rect.minY + 24, width: 8, height: 8)).fill()
        draw(text(tile.title.uppercased(), size: 13, weight: .semibold, color: Palette.secondary),
             x: rect.minX + 36, y: rect.minY + 20)
        draw(NSAttributedString(string: tile.value, attributes: [.font: Self.serif(52), .foregroundColor: Palette.text]),
             x: rect.minX + 18, y: rect.minY + 40)
        draw(text(tile.caption, size: 14, color: Palette.secondary), x: rect.minX + 20, y: rect.maxY - 36)
    }

    private func drawCharacters(top: CGFloat) {
        var x: CGFloat = 48
        for agent in summary.agents {
            let pick = characters[agent]
            let box = NSRect(x: x, y: top, width: 112, height: 112)
            Palette.tile.setFill()
            NSBezierPath(roundedRect: flip(box), xRadius: 14, yRadius: 14).fill()
            if let frame = pick?.frame {
                // 32 px sprite at 3x, whole pixels only.
                let sprite = NSRect(x: box.minX + 8, y: box.minY + 8, width: 96, height: 96)
                NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
                    .draw(in: flip(sprite), from: .zero, operation: .sourceOver, fraction: 1)
            }
            draw(text(agent.displayName, size: 20, weight: .bold), x: box.maxX + 16, y: top + 22)
            draw(text(pick?.name ?? "", size: 14, color: Palette.secondary), x: box.maxX + 16, y: top + 52)
            let time = stats[agent]?.agentSeconds ?? 0
            draw(text(String(localized: "\(DurationText.short(time)) today"), size: 14, weight: .medium, color: Palette.text,
                      monospacedDigits: true), x: box.maxX + 16, y: top + 74)
            x += 336
        }
    }

    private func drawMark() {
        let icon = PixelIcon.face(mood: .done, pointsPerPixel: 3, withBadge: false)
        let label = text("Deskmates", size: 22, weight: .heavy)
        let labelSize = label.size()
        let right: CGFloat = 1152, bottom: CGFloat = 627
        draw(label, x: right, y: bottom - labelSize.height, alignRight: true)
        let iconRect = NSRect(x: right - labelSize.width - 10 - icon.size.width,
                              y: bottom - labelSize.height / 2 - icon.size.height / 2,
                              width: icon.size.width, height: icon.size.height)
        icon.draw(in: flip(iconRect))
    }
}
