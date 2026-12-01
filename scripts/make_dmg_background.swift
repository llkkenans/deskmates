// Draws the DMG window background (640x400 points, written at 1x and 2x).
// Run: swift scripts/make_dmg_background.swift <output-dir>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/dmg-background", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(scale: CGFloat) -> Data {
    let size = NSSize(width: 640, height: 400)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Calm warm background (PICO-8-ish cream) with a floor stripe.
    NSColor(red: 0.99, green: 0.95, blue: 0.88, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor(red: 0.93, green: 0.85, blue: 0.74, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 640, height: 92).fill()

    // Arrow between the two icons (icons sit at y = 190 from the top).
    let arrow = NSBezierPath()
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 262, y: 210))
    arrow.line(to: NSPoint(x: 378, y: 210))
    arrow.move(to: NSPoint(x: 356, y: 230))
    arrow.line(to: NSPoint(x: 380, y: 210))
    arrow.line(to: NSPoint(x: 356, y: 190))
    NSColor(red: 0.37, green: 0.34, blue: 0.31, alpha: 0.55).setStroke()
    arrow.stroke()

    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let title: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
        .foregroundColor: NSColor(red: 0.2, green: 0.17, blue: 0.15, alpha: 1), .paragraphStyle: style]
    let body: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12),
        .foregroundColor: NSColor(red: 0.33, green: 0.29, blue: 0.26, alpha: 1), .paragraphStyle: style]
    ("Drag Deskmates to Applications" as NSString).draw(in: NSRect(x: 20, y: 52, width: 600, height: 22), withAttributes: title)
    ("Then open it. If macOS blocks it: System Settings > Privacy & Security > Open Anyway" as NSString)
        .draw(in: NSRect(x: 20, y: 26, width: 600, height: 20), withAttributes: body)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try render(scale: 1).write(to: out.appendingPathComponent("background.png"))
try render(scale: 2).write(to: out.appendingPathComponent("background@2x.png"))
print("wrote \(out.path)/background.png")
