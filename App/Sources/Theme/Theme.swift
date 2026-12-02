import AppKit
import DeskmatesCore
import ImageIO
import Observation
import os
import SwiftUI

/// The look: black surfaces, paper text, and mythological figures drawn in text-mode glyphs.
/// The palette only tints the glyphs of the figures (and a few highlights).
enum ThemePalette: String, CaseIterable, Identifiable, Sendable {
    case mono, gold, sea, rose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mono: String(localized: "Mono")
        case .gold: String(localized: "Gold")
        case .sea: String(localized: "Sea")
        case .rose: String(localized: "Rose")
        }
    }

    /// Background of every surface.
    var inkHex: UInt32 { 0x0A0A0B }
    /// Insets: boxes, fields, tiles.
    var deepHex: UInt32 { 0x161618 }
    /// Text and primary buttons.
    var paperHex: UInt32 { 0xF2F2F2 }

    /// The dots of the art and small highlights.
    var accentHex: UInt32 {
        switch self {
        case .mono: 0xE8E8E8
        case .gold: 0xF2D58A
        case .sea: 0xA9D6CF
        case .rose: 0xF4C7DA
        }
    }

    var ink: Color { Color(hex: inkHex) }
    var deep: Color { Color(hex: deepHex) }
    var paper: Color { Color(hex: paperHex) }
    var accent: Color { Color(hex: accentHex) }
    var nsInk: NSColor { NSColor(hex: inkHex) }
    var nsDeep: NSColor { NSColor(hex: deepHex) }
    var nsPaper: NSColor { NSColor(hex: paperHex) }
    var nsAccent: NSColor { NSColor(hex: accentHex) }
}

/// The chosen palette. Observable, so SwiftUI surfaces repaint when it changes; AppKit
/// surfaces listen to `Theme.didChange`.
@MainActor
@Observable
final class Theme {
    static let shared = Theme()
    static let didChange = Notification.Name("app.deskmates.themeDidChange")
    static let key = "theme.palette"

    var palette: ThemePalette {
        didSet {
            guard palette != oldValue else { return }
            UserDefaults.standard.set(palette.rawValue, forKey: Self.key)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    private init() {
        palette = UserDefaults.standard.string(forKey: Self.key).flatMap(ThemePalette.init(rawValue:)) ?? .mono
    }
}

// MARK: - Figures

/// Mythological figures drawn for Deskmates (scripts/make_myth_art.swift), shown as ASCII art.
enum Figure: String, CaseIterable, Sendable {
    case bust, owl, column, amphora, temple, laurel
}

@MainActor
final class FigureLibrary {
    static let shared = FigureLibrary()
    private var sources: [Figure: CGImage] = [:]
    private var cache: [String: CGImage] = [:]
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "art")

    /// The figure as ASCII art, `points` wide and tall, tinted by the palette. Cached.
    func ascii(_ figure: Figure, palette: ThemePalette, points: Int) -> CGImage? {
        let key = "\(figure.rawValue)-\(palette.rawValue)-\(points)"
        if let hit = cache[key] { return hit }
        guard let source = source(figure) else { return nil }
        let image = AsciiArt.render(source, tint: palette.nsAccent, points: points)
        cache[key] = image
        return image
    }

    private func source(_ figure: Figure) -> CGImage? {
        if let hit = sources[figure] { return hit }
        guard let url = Bundle.main.url(forResource: figure.rawValue, withExtension: "png", subdirectory: "Myth"),
              let data = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(data, 0, nil) else {
            log.error("missing figure \(figure.rawValue, privacy: .public)")
            return nil
        }
        sources[figure] = image
        return image
    }
}

/// Turns a shaded figure (gray on transparency) into text-mode art: each cell becomes a glyph
/// from a density ramp, brighter where the figure is lighter, with a little dust around it.
enum AsciiArt {
    static let ramp = Array(" .,:;-~=+*xo#%@")
    static let dust = Array(".·'`")

    static func render(_ source: CGImage, tint: NSColor, points: Int, scale: Int = 2) -> CGImage? {
        let px = points * scale
        let cellW = 7, cellH = 12 // 3.5 x 6 pt at 2x: fine enough for faces
        let cols = px / cellW, rows = px / cellH
        guard cols > 0, rows > 0, let cells = sample(source, cols: cols, rows: rows),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }

        let tintRGB = tint.usingColorSpace(.sRGB) ?? .white
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(cellH), weight: .regular)
        // Contrast stretch over the figure's own range, so every figure uses the whole ramp.
        let lit = cells.filter { $0.alpha > 0.4 }.map(\.light)
        let low = lit.min() ?? 0, high = max((lit.max() ?? 1), low + 0.01)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31)
        }
        for row in 0..<rows {
            for col in 0..<cols {
                let cell = cells[row * cols + col]
                let origin = NSPoint(x: col * cellW, y: px - (row + 1) * cellH)
                let glyph: Character
                let color: NSColor
                if cell.alpha > 0.4 {
                    let v = min(1, max(0, (cell.light - low) / (high - low) + (random() - 0.5) * 0.1))
                    glyph = ramp[max(1, min(ramp.count - 1, Int(v * Double(ramp.count))))]
                    let b = 0.3 + 0.7 * v
                    color = NSColor(srgbRed: tintRGB.redComponent * b, green: tintRGB.greenComponent * b,
                                    blue: tintRGB.blueComponent * b, alpha: 1)
                } else if random() < 0.012 {
                    glyph = dust[Int(random() * Double(dust.count)) % dust.count]
                    color = tintRGB.withAlphaComponent(0.3)
                } else {
                    continue
                }
                NSAttributedString(string: String(glyph), attributes: [.font: font, .foregroundColor: color]).draw(at: origin)
            }
        }
        return ctx.makeImage()
    }

    private struct Cell { var light: Double; var alpha: Double }

    /// Average brightness and coverage per cell (row 0 at the top).
    private static func sample(_ image: CGImage, cols: Int, rows: Int) -> [Cell]? {
        let w = cols * 2, h = rows * 2
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var cells: [Cell] = []
        cells.reserveCapacity(cols * rows)
        for row in 0..<rows {
            for col in 0..<cols {
                var light = 0.0, alpha = 0.0
                for dy in 0..<2 {
                    for dx in 0..<2 {
                        // Memory row 0 is the top of the image.
                        let i = ((row * 2 + dy) * w + col * 2 + dx) * 4
                        let a = Double(bytes[i + 3]) / 255
                        alpha += a
                        if a > 0 { light += Double(bytes[i]) / 255 } // premultiplied: r = gray * a
                    }
                }
                let coverage = alpha / 4
                cells.append(Cell(light: alpha > 0 ? light / alpha : 0, alpha: coverage))
            }
        }
        return cells
    }
}

// MARK: - Colours

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
