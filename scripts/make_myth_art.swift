#!/usr/bin/env swift
// Draws the mythological figures used behind the UI (bust, owl, column, amphora, temple,
// laurel) as shaded grayscale shapes on transparency. The app turns them into ASCII art.
//
//   swift scripts/make_myth_art.swift [output-dir]
//
// Original drawings: simple vector shapes with soft "marble" shading, no source images.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 400
let space = CGColorSpaceCreateDeviceGray()

func canvas() -> CGContext {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true)
    return ctx
}

func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: a) }

/// Fills `path` with marble shading: light from the upper left, darker towards the lower right.
func marble(_ ctx: CGContext, _ path: CGPath, light: CGFloat = 0.95, dark: CGFloat = 0.35) {
    let box = path.boundingBox
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [gray(light), gray((light + dark) / 2 + 0.08), gray(dark)] as CFArray,
                              locations: [0, 0.55, 1])!
    let center = CGPoint(x: box.minX + box.width * 0.32, y: box.maxY - box.height * 0.28)
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                           endRadius: max(box.width, box.height) * 0.95, options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}

func stroke(_ ctx: CGContext, _ path: CGPath, _ v: CGFloat, _ width: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(gray(v))
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2), transform: nil)
}

func leaf(_ cx: CGFloat, _ cy: CGFloat, length: CGFloat, width: CGFloat, angle: CGFloat) -> CGPath {
    var t = CGAffineTransform(translationX: cx, y: cy).rotated(by: angle)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: -length / 2, y: 0))
    p.addQuadCurve(to: CGPoint(x: length / 2, y: 0), control: CGPoint(x: 0, y: width))
    p.addQuadCurve(to: CGPoint(x: -length / 2, y: 0), control: CGPoint(x: 0, y: -width))
    return p.copy(using: &t)!
}

// MARK: - Figures (y grows upward)

func bust(_ c: CGContext) {
    // Drape over the shoulders.
    let drape = CGMutablePath()
    drape.move(to: CGPoint(x: 40, y: 0))
    drape.addCurve(to: CGPoint(x: 165, y: 128), control1: CGPoint(x: 60, y: 80), control2: CGPoint(x: 110, y: 118))
    drape.addLine(to: CGPoint(x: 240, y: 128))
    drape.addCurve(to: CGPoint(x: 360, y: 0), control1: CGPoint(x: 300, y: 118), control2: CGPoint(x: 345, y: 80))
    drape.closeSubpath()
    marble(c, drape, light: 0.9, dark: 0.3)
    for i in 0..<5 {
        let x = CGFloat(90 + i * 45)
        let fold = CGMutablePath()
        fold.move(to: CGPoint(x: x, y: 8))
        fold.addQuadCurve(to: CGPoint(x: x + 30, y: 108), control: CGPoint(x: x + 40, y: 50))
        stroke(c, fold, 0.28, 3)
    }
    // Brooch on the shoulder.
    marble(c, ellipse(258, 96, 14, 14), light: 1, dark: 0.5)
    stroke(c, ellipse(258, 96, 14, 14), 0.3, 2)

    // Neck.
    let neck = CGPath(roundedRect: CGRect(x: 168, y: 108, width: 66, height: 86), cornerWidth: 20, cornerHeight: 20, transform: nil)
    marble(c, neck, light: 0.85, dark: 0.35)

    // Head.
    let head = ellipse(202, 252, 70, 86)
    marble(c, head, light: 1, dark: 0.45)
    // Curls around the crown and sides.
    for i in 0..<15 {
        let a = CGFloat.pi * (0.05 + Double(i) / 14 * 0.9)
        let x = 202 + cos(a) * 70, y = 262 + sin(a) * 82
        marble(c, ellipse(x, y, 17, 15), light: 0.95, dark: 0.4)
        stroke(c, ellipse(x, y, 9, 7), 0.35, 2)
    }
    // Laurel wreath across the brow.
    for i in 0..<14 {
        let a = CGFloat.pi * (0.1 + Double(i) / 13 * 0.8)
        let x = 202 + cos(a) * 78, y = 282 + sin(a) * 72
        marble(c, leaf(x, y, length: 34, width: 10, angle: a + .pi / 2 + (i < 7 ? 0.5 : -0.5)), light: 0.75, dark: 0.18)
    }
    // Face: brow, eyes, nose, mouth.
    stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: 160, y: 268)); p.addQuadCurve(to: CGPoint(x: 196, y: 270), control: CGPoint(x: 178, y: 280)); return p }(), 0.35, 4)
    stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: 210, y: 270)); p.addQuadCurve(to: CGPoint(x: 246, y: 268), control: CGPoint(x: 228, y: 280)); return p }(), 0.35, 4)
    c.setFillColor(gray(0.2)); c.addPath(ellipse(178, 255, 11, 5)); c.addPath(ellipse(228, 255, 11, 5)); c.fillPath()
    let nose = CGMutablePath()
    nose.move(to: CGPoint(x: 203, y: 266)); nose.addLine(to: CGPoint(x: 196, y: 222)); nose.addLine(to: CGPoint(x: 212, y: 218))
    stroke(c, nose, 0.32, 4)
    stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: 192, y: 198)); p.addLine(to: CGPoint(x: 216, y: 198)); return p }(), 0.3, 4)
    // Eye sockets and the shadow under the jaw, for a carved look.
    c.setFillColor(gray(0.0, 0.18)); c.addPath(ellipse(178, 256, 20, 11)); c.addPath(ellipse(228, 256, 20, 11)); c.fillPath()
    c.setFillColor(gray(0.0, 0.22)); c.addPath(ellipse(202, 172, 46, 14)); c.fillPath()
}

func owl(_ c: CGContext) {
    // Branch.
    let branch = CGPath(roundedRect: CGRect(x: 40, y: 38, width: 320, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil)
    marble(c, branch, light: 0.6, dark: 0.25)
    for (x, a) in [(70.0, 0.6), (320.0, -0.6), (110.0, -0.5)] { marble(c, leaf(x, 72, length: 50, width: 14, angle: a), light: 0.8, dark: 0.3) }
    // Body.
    let body = ellipse(200, 170, 98, 120)
    marble(c, body, light: 0.95, dark: 0.35)
    // Breast feathers: rows of little arcs.
    for row in 0..<5 {
        for col in 0..<(6 - abs(row - 2)) {
            let x = 200 + (CGFloat(col) - CGFloat(5 - abs(row - 2)) / 2) * 28, y = 165 - CGFloat(row) * 22
            let arc = CGMutablePath(); arc.addArc(center: CGPoint(x: x, y: y), radius: 10, startAngle: .pi * 1.1, endAngle: .pi * 1.9, clockwise: false)
            stroke(c, arc, 0.4, 3)
        }
    }
    // Wings.
    for side in [-1.0, 1.0] {
        let wing = CGMutablePath()
        wing.move(to: CGPoint(x: 200 + side * 70, y: 240))
        wing.addQuadCurve(to: CGPoint(x: 200 + side * 60, y: 70), control: CGPoint(x: 200 + side * 130, y: 150))
        wing.addQuadCurve(to: CGPoint(x: 200 + side * 70, y: 240), control: CGPoint(x: 200 + side * 85, y: 160))
        marble(c, wing, light: 0.75, dark: 0.25)
    }
    // Head with ear tufts.
    let head = ellipse(200, 300, 92, 68)
    marble(c, head, light: 1, dark: 0.45)
    for side in [-1.0, 1.0] {
        let tuft = CGMutablePath()
        tuft.move(to: CGPoint(x: 200 + side * 50, y: 350)); tuft.addLine(to: CGPoint(x: 200 + side * 88, y: 392)); tuft.addLine(to: CGPoint(x: 200 + side * 84, y: 330))
        tuft.closeSubpath()
        marble(c, tuft, light: 0.9, dark: 0.4)
        // Eyes: disc, ring, pupil, glint.
        let ex = 200 + side * 40
        marble(c, ellipse(ex, 300, 32, 32), light: 1, dark: 0.7)
        stroke(c, ellipse(ex, 300, 32, 32), 0.35, 4)
        c.setFillColor(gray(0.08)); c.addPath(ellipse(ex, 298, 15, 15)); c.fillPath()
        c.setFillColor(gray(1)); c.addPath(ellipse(ex - 5, 304, 4, 4)); c.fillPath()
    }
    // Beak.
    let beak = CGMutablePath()
    beak.move(to: CGPoint(x: 188, y: 282)); beak.addLine(to: CGPoint(x: 212, y: 282)); beak.addLine(to: CGPoint(x: 200, y: 252)); beak.closeSubpath()
    marble(c, beak, light: 0.7, dark: 0.3)
    // Feet.
    for x in [175.0, 225.0] { for d in [-8.0, 0, 8] { stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: x, y: 62)); p.addLine(to: CGPoint(x: x + d, y: 44)); return p }(), 0.5, 5) } }
}

func column(_ c: CGContext) {
    // Steps.
    marble(c, CGPath(rect: CGRect(x: 90, y: 0, width: 220, height: 22), transform: nil), light: 0.8, dark: 0.3)
    marble(c, CGPath(rect: CGRect(x: 110, y: 22, width: 180, height: 18), transform: nil), light: 0.85, dark: 0.35)
    marble(c, ellipse(200, 48, 80, 12), light: 0.9, dark: 0.4)
    // Shaft with fluting.
    let shaft = CGMutablePath()
    shaft.move(to: CGPoint(x: 140, y: 50)); shaft.addLine(to: CGPoint(x: 148, y: 320)); shaft.addLine(to: CGPoint(x: 252, y: 320)); shaft.addLine(to: CGPoint(x: 260, y: 50)); shaft.closeSubpath()
    marble(c, shaft, light: 0.98, dark: 0.35)
    for i in 1..<8 {
        let t = CGFloat(i) / 8
        stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: 140 + t * 120, y: 56)); p.addLine(to: CGPoint(x: 148 + t * 104, y: 316)); return p }(), 0.45, 3)
    }
    // Ionic capital: abacus and two volutes.
    marble(c, CGPath(rect: CGRect(x: 120, y: 320, width: 160, height: 22), transform: nil), light: 0.9, dark: 0.4)
    marble(c, CGPath(rect: CGRect(x: 105, y: 352, width: 190, height: 18), transform: nil), light: 0.95, dark: 0.45)
    for side in [-1.0, 1.0] {
        let cx = 200 + side * 88, cy = 340.0
        marble(c, ellipse(cx, cy, 30, 30), light: 0.95, dark: 0.45)
        let spiral = CGMutablePath()
        for step in 0...120 {
            let t = CGFloat(step) / 120, a = t * .pi * 5 * side, r = 26 * (1 - t * 0.85)
            let p = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
            step == 0 ? spiral.move(to: p) : spiral.addLine(to: p)
        }
        stroke(c, spiral, 0.3, 3)
    }
}

func amphora(_ c: CGContext) {
    let vase = CGMutablePath()
    vase.move(to: CGPoint(x: 165, y: 10)); vase.addLine(to: CGPoint(x: 235, y: 10))
    vase.addCurve(to: CGPoint(x: 300, y: 210), control1: CGPoint(x: 245, y: 60), control2: CGPoint(x: 320, y: 120))
    vase.addCurve(to: CGPoint(x: 228, y: 300), control1: CGPoint(x: 285, y: 270), control2: CGPoint(x: 230, y: 280))
    vase.addLine(to: CGPoint(x: 232, y: 352)); vase.addLine(to: CGPoint(x: 252, y: 370)); vase.addLine(to: CGPoint(x: 148, y: 370))
    vase.addLine(to: CGPoint(x: 168, y: 352)); vase.addLine(to: CGPoint(x: 172, y: 300))
    vase.addCurve(to: CGPoint(x: 100, y: 210), control1: CGPoint(x: 170, y: 280), control2: CGPoint(x: 115, y: 270))
    vase.addCurve(to: CGPoint(x: 165, y: 10), control1: CGPoint(x: 80, y: 120), control2: CGPoint(x: 155, y: 60))
    vase.closeSubpath()
    marble(c, vase, light: 0.95, dark: 0.3)
    // Handles.
    for side in [-1.0, 1.0] {
        let h = CGMutablePath()
        h.move(to: CGPoint(x: 200 + side * 32, y: 340)); h.addCurve(to: CGPoint(x: 200 + side * 92, y: 250), control1: CGPoint(x: 200 + side * 110, y: 350), control2: CGPoint(x: 200 + side * 112, y: 290))
        stroke(c, h, 0.75, 12)
        stroke(c, h, 0.4, 3)
    }
    // Bands: a dark figure band and a meander key.
    c.saveGState(); c.addPath(vase); c.clip()
    c.setFillColor(gray(0.18)); c.fill(CGRect(x: 0, y: 130, width: 400, height: 90))
    // Palmettes in the dark band: fans of light leaves.
    for x in stride(from: 120.0, through: 280.0, by: 40.0) {
        for k in -2...2 { marble(c, leaf(x + Double(k) * 3, 175, length: 34, width: 6, angle: .pi / 2 + Double(k) * 0.32), light: 0.9, dark: 0.5) }
        c.setFillColor(gray(0.85)); c.addPath(ellipse(x, 150, 4, 4)); c.fillPath()
    }
    for i in 0..<12 {
        let x = 100 + CGFloat(i) * 18
        let key = CGMutablePath()
        key.move(to: CGPoint(x: x, y: 236)); key.addLine(to: CGPoint(x: x, y: 252)); key.addLine(to: CGPoint(x: x + 12, y: 252)); key.addLine(to: CGPoint(x: x + 12, y: 242)); key.addLine(to: CGPoint(x: x + 6, y: 242))
        stroke(c, key, 0.25, 3)
    }
    c.restoreGState()
}

func temple(_ c: CGContext) {
    marble(c, CGPath(rect: CGRect(x: 20, y: 0, width: 360, height: 20), transform: nil), light: 0.8, dark: 0.3)
    marble(c, CGPath(rect: CGRect(x: 34, y: 20, width: 332, height: 18), transform: nil), light: 0.85, dark: 0.35)
    for i in 0..<6 {
        let x = 52 + CGFloat(i) * 56
        marble(c, CGPath(rect: CGRect(x: x, y: 38, width: 32, height: 200), transform: nil), light: 0.98, dark: 0.4)
        for f in 1..<4 { stroke(c, { let p = CGMutablePath(); p.move(to: CGPoint(x: x + CGFloat(f) * 8, y: 42)); p.addLine(to: CGPoint(x: x + CGFloat(f) * 8, y: 234)); return p }(), 0.5, 2) }
        marble(c, CGPath(rect: CGRect(x: x - 6, y: 238, width: 44, height: 12), transform: nil), light: 0.9, dark: 0.45)
    }
    marble(c, CGPath(rect: CGRect(x: 30, y: 250, width: 340, height: 40), transform: nil), light: 0.92, dark: 0.4)
    for i in 0..<14 { c.setFillColor(gray(0.35)); c.fill(CGRect(x: 40 + CGFloat(i) * 24, y: 262, width: 8, height: 20)) }
    let pediment = CGMutablePath()
    pediment.move(to: CGPoint(x: 20, y: 290)); pediment.addLine(to: CGPoint(x: 200, y: 372)); pediment.addLine(to: CGPoint(x: 380, y: 290)); pediment.closeSubpath()
    marble(c, pediment, light: 1, dark: 0.45)
    let inner = CGMutablePath()
    inner.move(to: CGPoint(x: 62, y: 300)); inner.addLine(to: CGPoint(x: 200, y: 360)); inner.addLine(to: CGPoint(x: 338, y: 300)); inner.closeSubpath()
    stroke(c, inner, 0.4, 3)
}

func laurel(_ c: CGContext) {
    for side in [-1.0, 1.0] {
        let stem = CGMutablePath()
        for step in 0...60 {
            let t = CGFloat(step) / 60, a = .pi * (1.5 + side * (0.08 + t * 0.78))
            let p = CGPoint(x: 200 + cos(a) * 150, y: 200 + sin(a) * 150)
            step == 0 ? stem.move(to: p) : stem.addLine(to: p)
        }
        stroke(c, stem, 0.5, 5)
        for i in 0..<11 {
            let t = CGFloat(i) / 10, a = .pi * (1.5 + side * (0.12 + t * 0.74))
            let x = 200 + cos(a) * 150, y = 200 + sin(a) * 150
            let tangent = a + .pi / 2
            for (o, tilt) in [(18.0, 0.55), (-18.0, -0.55)] {
                let lx = x + cos(a) * o, ly = y + sin(a) * o
                marble(c, leaf(lx, ly, length: 46, width: 13, angle: tangent + tilt * side), light: 0.95, dark: 0.35)
            }
        }
    }
    // Ribbon at the bottom.
    let ribbon = CGMutablePath()
    ribbon.move(to: CGPoint(x: 200, y: 56)); ribbon.addLine(to: CGPoint(x: 160, y: 14)); ribbon.addLine(to: CGPoint(x: 178, y: 10)); ribbon.addLine(to: CGPoint(x: 200, y: 44))
    ribbon.addLine(to: CGPoint(x: 222, y: 10)); ribbon.addLine(to: CGPoint(x: 240, y: 14)); ribbon.closeSubpath()
    marble(c, ribbon, light: 0.9, dark: 0.4)
}

// MARK: - Output

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Resources/Myth", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let figures: [(String, (CGContext) -> Void)] = [
    ("bust", bust), ("owl", owl), ("column", column), ("amphora", amphora), ("temple", temple), ("laurel", laurel),
]
for (name, draw) in figures {
    let ctx = canvas()
    draw(ctx)
    let image = ctx.makeImage()!
    let url = outDir.appendingPathComponent("\(name).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(name)") }
}
print("Wrote \(figures.count) figures to \(outDir.path)")
