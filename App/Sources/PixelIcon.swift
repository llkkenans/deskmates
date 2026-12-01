import AppKit

/// Placeholder menu bar mascot, drawn from a pixel grid at an integer scale so
/// every logical pixel lands on whole points (crisp on 1x and 2x displays).
enum PixelIcon {
    /// 9x9 grid, 2 pt per pixel = 18 pt, the standard menu bar glyph height.
    private static let rows: [String] = [
        "..OOOOO..",
        ".OsssssO.",
        "OsssssssO",
        "OsesssesO",
        "OsesssesO",
        "OcsssssCO",
        "OsssmsssO",
        ".OsssssO.",
        "..OOOOO..",
    ]

    private static let palette: [Character: NSColor] = [
        "O": NSColor(srgbRed: 0x29 / 255, green: 0x1F / 255, blue: 0x2E / 255, alpha: 1), // outline
        "s": NSColor(srgbRed: 0xF2 / 255, green: 0xB0 / 255, blue: 0x7A / 255, alpha: 1), // warm skin
        "e": NSColor(srgbRed: 0x29 / 255, green: 0x1F / 255, blue: 0x2E / 255, alpha: 1), // eyes
        "c": NSColor(srgbRed: 0xE8 / 255, green: 0x7A / 255, blue: 0x6E / 255, alpha: 1), // cheek
        "C": NSColor(srgbRed: 0xE8 / 255, green: 0x7A / 255, blue: 0x6E / 255, alpha: 1), // cheek
        "m": NSColor(srgbRed: 0x8C / 255, green: 0x3B / 255, blue: 0x3B / 255, alpha: 1), // mouth
    ]

    static func face(pointsPerPixel: CGFloat = 2) -> NSImage {
        let height = rows.count
        let width = rows.map(\.count).max() ?? 0
        let size = NSSize(width: CGFloat(width) * pointsPerPixel, height: CGFloat(height) * pointsPerPixel)

        let image = NSImage(size: size, flipped: true) { _ in
            NSGraphicsContext.current?.imageInterpolation = .none
            NSGraphicsContext.current?.shouldAntialias = false
            for (y, row) in rows.enumerated() {
                for (x, char) in row.enumerated() {
                    guard let color = palette[char] else { continue }
                    color.setFill()
                    NSRect(x: CGFloat(x) * pointsPerPixel,
                           y: CGFloat(y) * pointsPerPixel,
                           width: pointsPerPixel,
                           height: pointsPerPixel).fill()
                }
            }
            return true
        }
        image.isTemplate = false // keep the colours
        image.accessibilityDescription = "Deskmates"
        return image
    }
}
