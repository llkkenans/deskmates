import AppKit
import DeskmatesCore

/// Placeholder menu bar mascot, drawn from a pixel grid at an integer scale so
/// every logical pixel lands on whole points (crisp on 1x and 2x displays).
///
/// 12x9 grid: a 9x9 face, a 1 px gap and a 2 px mood badge on the right. The width never
/// changes between moods so the menu bar does not shift.
enum PixelIcon {
    private struct Face {
        var eyes: (String, String)   // rows 3 and 4
        var mouth: (String, String)  // rows 6 and 7
        var skin: NSColor = Palette.skin
    }

    private enum Palette {
        static let outline = rgb(0x29, 0x1F, 0x2E)
        static let skin = rgb(0xF2, 0xB0, 0x7A)
        static let sleepySkin = rgb(0xC9, 0xB3, 0xA6)
        static let cheek = rgb(0xE8, 0x7A, 0x6E)
        static let mouth = rgb(0x8C, 0x3B, 0x3B)
        static let amber = rgb(0xFF, 0xA3, 0x00)
        static let red = rgb(0xE0, 0x3C, 0x3C)
        static let green = rgb(0x3D, 0xB8, 0x5A)
        static let blue = rgb(0x4D, 0x9B, 0xE6)
        static let grey = rgb(0x8A, 0x86, 0x94)

        static func rgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }

    private static let openEyes = ("OsesssesO", "OsesssesO")
    private static let squint = ("OsssssssO", "OeessseeO")
    private static let plainMouth = ("OsssmsssO", ".OsssssO.")

    private static func face(for mood: Mood?) -> Face {
        switch mood {
        case .waiting: Face(eyes: openEyes, mouth: ("OsssmsssO", ".OssmssO."))
        case .error: Face(eyes: openEyes, mouth: ("OssmmmssO", ".OmsssmO."))
        case .working: Face(eyes: squint, mouth: ("OssmmmssO", ".OsssssO."))
        case .thinking: Face(eyes: ("OsesssesO", "OsssssssO"), mouth: ("OssssmssO", ".OsssssO."))
        case .done: Face(eyes: openEyes, mouth: ("OsmsssmsO", ".OsmmmsO."))
        case .sleeping: Face(eyes: squint, mouth: plainMouth, skin: Palette.sleepySkin)
        case .idle, nil: Face(eyes: openEyes, mouth: plainMouth)
        }
    }

    /// 2x9 badge, one string per row (top to bottom).
    private static func badge(for mood: Mood?) -> (rows: [String], color: NSColor)? {
        switch mood {
        case .waiting: (["xx", "xx", "xx", "xx", "xx", "..", "xx", "..", ".."], Palette.amber)
        case .error: (["xx", "xx", "xx", "xx", "xx", "..", "xx", "..", ".."], Palette.red)
        case .working: (["..", "..", "xx", "xx", "..", "..", "..", "..", ".."], Palette.green)
        case .thinking: (["x.", "..", ".x", "..", "x.", "..", "..", "..", ".."], Palette.blue)
        case .done: (["..", "..", "..", "..", "..", "..", "..", "xx", "xx"], Palette.green)
        case .sleeping: (["xx", ".x", "x.", "xx", "..", "..", "..", "..", ".."], Palette.grey)
        case .idle, nil: nil
        }
    }

    static func face(mood: Mood? = nil, pointsPerPixel: CGFloat = 2, withBadge: Bool = true) -> NSImage {
        let f = face(for: mood)
        let rows = ["..OOOOO..", ".OsssssO.", "OsssssssO", f.eyes.0, f.eyes.1,
                    "OcsssssCO", f.mouth.0, f.mouth.1, "..OOOOO.."]
        let badge = withBadge ? badge(for: mood) : nil
        let columns = withBadge ? 12 : 9
        let size = NSSize(width: CGFloat(columns) * pointsPerPixel, height: CGFloat(rows.count) * pointsPerPixel)
        let colors: [Character: NSColor] = ["O": Palette.outline, "s": f.skin, "e": Palette.outline,
                                            "c": Palette.cheek, "C": Palette.cheek, "m": Palette.mouth]

        let image = NSImage(size: size, flipped: true) { _ in
            NSGraphicsContext.current?.imageInterpolation = .none
            NSGraphicsContext.current?.shouldAntialias = false
            func pixel(_ x: Int, _ y: Int, _ color: NSColor) {
                color.setFill()
                NSRect(x: CGFloat(x) * pointsPerPixel, y: CGFloat(y) * pointsPerPixel,
                       width: pointsPerPixel, height: pointsPerPixel).fill()
            }
            for (y, row) in rows.enumerated() {
                for (x, char) in row.enumerated() {
                    if let color = colors[char] { pixel(x, y, color) }
                }
            }
            if let badge {
                for (y, row) in badge.rows.enumerated() {
                    for (x, char) in row.enumerated() where char == "x" { pixel(10 + x, y, badge.color) }
                }
            }
            return true
        }
        image.isTemplate = false // keep the colours
        image.accessibilityDescription = mood.map { "Deskmates: \($0)" } ?? "Deskmates"
        return image
    }
}
