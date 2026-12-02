#!/usr/bin/env swift
// Draws the placeholder pixel art and writes PNG + JSON into App/Resources/Sprites/.
//
//   swift scripts/make_placeholder_sprites.swift [output-dir]
//
// Everything uses the 16-colour PICO-8 palette, a 1 px dark outline and 2-4 frame loops.
// No logos: the two agents are told apart by silhouette (tuft vs. beanie + glasses) and palette.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Palette

let palette: [UInt32] = [
    0x000000, 0x1D2B53, 0x7E2553, 0x008751, 0xAB5236, 0x5F574F, 0xC2C3C7, 0xFFF1E8,
    0xFF004D, 0xFFA300, 0xFFEC27, 0x00E436, 0x29ADFF, 0x83769C, 0xFF77A8, 0xFFCCAA,
    0xD97757, 0xB2583E, // 16-17: the Claude Code mascot's clay orange and its shade
]
let black = 0, navy = 1, plum = 2, forest = 3, brown = 4, slate = 5, silver = 6, white = 7
let red = 8, orange = 9, yellow = 10, green = 11, blue = 12, lavender = 13, pink = 14, peach = 15
let clay = 16, clayShade = 17
let outlineColor = black

func hex(_ c: Int) -> String { String(format: "#%06X", palette[c]) }

// MARK: - Pixel grid

struct Grid {
    let w: Int, h: Int
    var px: [Int]

    init(_ w: Int, _ h: Int) { self.w = w; self.h = h; px = Array(repeating: -1, count: w * h) }

    subscript(x: Int, y: Int) -> Int {
        get { x >= 0 && y >= 0 && x < w && y < h ? px[y * w + x] : -1 }
        set { if x >= 0 && y >= 0 && x < w && y < h { px[y * w + x] = newValue } }
    }

    mutating func dot(_ x: Int, _ y: Int, _ c: Int) { self[x, y] = c }

    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Int) {
        for yy in y..<(y + h) { for xx in x..<(x + w) { self[xx, yy] = c } }
    }

    /// Rectangle with its four corner pixels cut off.
    mutating func round(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Int) {
        rect(x, y, w, h, c)
        for (cx, cy) in [(x, y), (x + w - 1, y), (x, y + h - 1), (x + w - 1, y + h - 1)] { self[cx, cy] = -1 }
    }

    /// 1 px outline on every transparent pixel that touches a filled one (4-neighbourhood).
    mutating func outline(_ c: Int = outlineColor) {
        let source = self
        for y in 0..<h {
            for x in 0..<w where source[x, y] == -1 {
                if source[x - 1, y] >= 0 || source[x + 1, y] >= 0 || source[x, y - 1] >= 0 || source[x, y + 1] >= 0 {
                    self[x, y] = c
                }
            }
        }
    }

    mutating func blit(_ g: Grid, _ ox: Int, _ oy: Int) {
        for y in 0..<g.h { for x in 0..<g.w where g[x, y] >= 0 { self[ox + x, oy + y] = g[x, y] } }
    }

    func flippedH() -> Grid {
        var out = Grid(w, h)
        for y in 0..<h { for x in 0..<w { out[w - 1 - x, y] = self[x, y] } }
        return out
    }
}

/// Draws a small shape on its own layer, outlines it, and stamps it on top.
func stamp(_ g: inout Grid, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ draw: (inout Grid) -> Void) {
    var layer = Grid(w + 2, h + 2)
    draw(&layer)
    layer.outline()
    g.blit(layer, x - 1, y - 1)
}

// MARK: - Characters

struct Style {
    var name: String
    var hoodie: Int
    var hoodieShade: Int
    var pants: Int
    var hair: Int
    var beanie: Bool
    var glasses: Bool
    var variants: [[Int: Int]] // colour maps for palette-swapped duplicates
}

enum Eyes { case open, blink, up, down, downLeft, side(Int), closed, happy, cross, wide }
enum Arms { case down, type(left: Bool), up, out, raiseRight, holdPaper(Int) }
enum Legs { case stand, walkA, walkB }
enum Icon { case none, dots(Int), terminal(Bool), globe(Int), z(Int), sweat(Int), plane(Int) }

struct Pose {
    var eyes: Eyes = .open
    var mouth: Int? = nil // nil = small smile
    var arms: Arms = .down
    var legs: Legs = .stand
    var bob = 0
    var icon: Icon = .none
}

func character(_ s: Style, _ p: Pose) -> Grid {
    var g = Grid(32, 32)
    let b = p.bob

    // Legs and shoes.
    func leg(_ x: Int, lift: Int) {
        g.rect(x, 26 + b, 3, 4 - lift, s.pants)
        g.rect(x, 30 + b - lift, 3, 1, navy)
    }
    switch p.legs {
    case .stand: leg(12, lift: 0); leg(17, lift: 0)
    case .walkA: leg(12, lift: 0); leg(17, lift: 1)
    case .walkB: leg(12, lift: 1); leg(17, lift: 0)
    }

    // Torso.
    g.round(10, 18 + b, 12, 8, s.hoodie)
    g.rect(11, 25 + b, 10, 1, s.hoodieShade)

    // Arms (filled before the outline so they share it).
    switch p.arms {
    case .down:
        g.rect(8, 19 + b, 2, 5, s.hoodie); g.rect(22, 19 + b, 2, 5, s.hoodie)
        g.rect(8, 24 + b, 2, 1, peach); g.rect(22, 24 + b, 2, 1, peach)
    case .type(let left):
        g.rect(8, 19 + b, 2, 2, s.hoodie); g.rect(22, 19 + b, 2, 2, s.hoodie)
        g.rect(9, (left ? 20 : 21) + b, 2, 1, s.hoodie); g.rect(21, (left ? 21 : 20) + b, 2, 1, s.hoodie)
        g.rect(9, (left ? 21 : 22) + b, 2, 1, peach); g.rect(21, (left ? 22 : 21) + b, 2, 1, peach)
    case .up:
        g.rect(8, 11 + b, 2, 8, s.hoodie); g.rect(22, 11 + b, 2, 8, s.hoodie)
        g.rect(8, 10 + b, 2, 1, peach); g.rect(22, 10 + b, 2, 1, peach)
    case .out:
        g.rect(6, 18 + b, 4, 2, s.hoodie); g.rect(22, 18 + b, 4, 2, s.hoodie)
        g.rect(5, 17 + b, 1, 2, peach); g.rect(26, 17 + b, 1, 2, peach)
    case .raiseRight:
        g.rect(8, 19 + b, 2, 5, s.hoodie); g.rect(8, 24 + b, 2, 1, peach)
        g.rect(22, 12 + b, 2, 7, s.hoodie); g.rect(22, 11 + b, 2, 1, peach)
    case .holdPaper(let dy):
        g.rect(8, 19 + b, 2, 2, s.hoodie); g.rect(22, 19 + b, 2, 5, s.hoodie)
        g.rect(22, 24 + b, 2, 1, peach)
        g.rect(4, 12 + b + dy, 7, 9, white)
    }

    // Head.
    g.round(10, 6 + b, 12, 12, peach)
    if s.beanie {
        g.round(9, 3 + b, 14, 6, lavender)
        g.rect(9, 8 + b, 14, 1, slate)
        g.round(14, 1 + b, 4, 3, white)
    } else {
        g.round(10, 5 + b, 12, 4, s.hair)
        g.rect(10, 9 + b, 2, 2, s.hair); g.rect(20, 9 + b, 2, 2, s.hair)
        g.rect(15, 3 + b, 2, 2, s.hair); g.dot(17, 2 + b, s.hair) // tuft
    }

    g.outline()

    // Details on top of the outline.
    if s.glasses {
        for x in [11, 17] {
            g.rect(x, 10 + b, 4, 1, navy); g.rect(x, 13 + b, 4, 1, navy)
            g.rect(x, 10 + b, 1, 4, navy); g.rect(x + 3, 10 + b, 1, 4, navy)
        }
        g.rect(15, 11 + b, 2, 1, navy)
    }
    let ex = [13, 18], ey = 11 + b
    switch p.eyes {
    case .open: for x in ex { g.rect(x, ey, 1, 2, black) }
    case .blink, .closed: for x in ex { g.rect(x - 1, ey + 1, 2, 1, black) }
    case .up: for x in ex { g.rect(x, ey - 1, 1, 2, black) }
    case .down: for x in ex { g.rect(x, ey + 1, 1, 2, black) }
    case .downLeft: for x in ex { g.rect(x - 1, ey + 1, 1, 2, black) }
    case .side(let d): for x in ex { g.rect(x + d, ey, 1, 2, black) }
    case .happy: for x in ex { g.dot(x - 1, ey + 1, black); g.dot(x, ey, black); g.dot(x + 1, ey + 1, black) }
    case .cross:
        for x in ex { g.dot(x - 1, ey, black); g.dot(x + 1, ey, black); g.dot(x, ey + 1, black)
                      g.dot(x - 1, ey + 2, black); g.dot(x + 1, ey + 2, black) }
    case .wide: for x in ex { g.rect(x - 1, ey - 1, 2, 3, black); g.dot(x - 1, ey - 1, white) }
    }
    if !s.glasses { g.dot(11, 14 + b, pink); g.dot(20, 14 + b, pink) }
    switch p.mouth {
    case nil: g.rect(15, 15 + b, 2, 1, plum)
    case 1?: g.rect(15, 15 + b, 2, 2, plum)              // "o"
    case 2?: g.rect(14, 15 + b, 4, 1, plum); g.dot(15, 16 + b, red); g.dot(16, 16 + b, red) // grin
    case 3?: g.rect(14, 16 + b, 4, 1, plum); g.dot(14, 15 + b, plum); g.dot(17, 15 + b, plum) // frown
    default: break
    }
    if case .holdPaper(let dy) = p.arms {
        g.rect(5, 14 + b + dy, 5, 1, silver); g.rect(5, 16 + b + dy, 4, 1, silver); g.rect(5, 18 + b + dy, 5, 1, silver)
    }
    // Hoodie detail: strings for the warm agent, a zip for the cool one.
    if s.beanie { g.rect(16, 19 + b, 1, 6, silver) } else { g.dot(14, 19 + b, white); g.dot(17, 19 + b, white) }

    drawIcon(&g, p.icon)
    return g
}

/// Status icon, top right, outside the head.
func drawIcon(_ g: inout Grid, _ icon: Icon) {
    switch icon {
    case .none: break
    case .dots(let n):
        for (i, (x, y)) in [(24, 8), (26, 5), (28, 2)].enumerated() where i < n {
            stamp(&g, x, y, 2, 2) { $0.rect(1, 1, 2, 2, white) }
        }
    case .terminal(let cursor):
        stamp(&g, 23, 1, 8, 6) { l in
            l.rect(1, 1, 8, 6, navy)
            l.dot(2, 3, green); l.dot(3, 4, green); l.dot(2, 5, green)
            if cursor { l.rect(5, 5, 2, 1, green) }
        }
    case .globe(let f):
        stamp(&g, 24, 1, 7, 7) { l in
            l.round(1, 1, 7, 7, blue)
            let land = f == 0 ? [(2, 3), (3, 3), (3, 4), (5, 5), (6, 5), (5, 6)] : [(3, 2), (4, 3), (4, 4), (6, 4), (2, 6), (3, 6)]
            for (x, y) in land { l.dot(x, y, green) }
        }
    case .z(let n):
        if n >= 1 { stamp(&g, 23, 7, 3, 3) { l in l.rect(1, 1, 3, 1, white); l.dot(2, 2, white); l.rect(1, 3, 3, 1, white) } }
        if n >= 2 { stamp(&g, 26, 1, 4, 4) { l in l.rect(1, 1, 4, 1, white); l.dot(3, 2, white); l.dot(2, 3, white); l.rect(1, 4, 4, 1, white) } }
    case .sweat(let dy):
        stamp(&g, 23, 7 + dy, 2, 3) { l in l.dot(1, 1, blue); l.rect(1, 2, 2, 2, blue) }
    case .plane(let dx):
        stamp(&g, 23 + dx, 2, 6, 4) { l in
            l.rect(1, 1, 2, 1, white); l.rect(1, 2, 4, 1, white); l.rect(1, 3, 6, 1, white); l.rect(3, 4, 2, 1, silver)
        }
    }
}

/// The Claude Code mascot: a flat clay-orange block with stub arms, tall slit eyes and
/// four short legs. Same 32x32 frame and poses as the other characters.
func mascot(_ p: Pose) -> Grid {
    var g = Grid(32, 32)
    let b = p.bob
    // Seated poses sit high so the eyes clear the laptop; walking poses stand on the floor.
    let walking: Bool
    switch p.legs { case .stand: walking = b < 0; default: walking = true }
    let top = (walking ? 16 : 6) + b

    // Four legs, two pairs; walking lifts one pair.
    var lift = (0, 0)
    switch p.legs {
    case .stand: break
    case .walkA: lift = (1, 0)
    case .walkB: lift = (0, 1)
    }
    for (x, l) in [(8, lift.0), (11, lift.1), (19, lift.0), (22, lift.1)] { g.rect(x, top + 12, 2, 3 - l, clay) }

    // Body.
    g.rect(7, top, 18, 12, clay)
    g.rect(7, top + 11, 18, 1, clayShade)

    // Arms: little side stubs, posed like the others.
    switch p.arms {
    case .down, .holdPaper:
        g.rect(4, top + 5, 3, 3, clay); g.rect(25, top + 5, 3, 3, clay)
    case .type(let left):
        g.rect(4, top + (left ? 5 : 6), 3, 3, clay); g.rect(25, top + (left ? 6 : 5), 3, 3, clay)
    case .up:
        g.rect(4, top - 4, 3, 7, clay); g.rect(25, top - 4, 3, 7, clay)
    case .out:
        g.rect(2, top + 4, 5, 3, clay); g.rect(25, top + 4, 5, 3, clay)
    case .raiseRight:
        g.rect(4, top + 5, 3, 3, clay); g.rect(25, top - 4, 3, 7, clay)
    }
    if case .holdPaper(let dy) = p.arms { g.rect(2, top + 3 + dy, 8, 9, white) }

    g.outline()

    // Eyes: tall slits, moved for each mood.
    let ex = [10, 21], ey = top + 3
    switch p.eyes {
    case .open: for x in ex { g.rect(x, ey, 1, 3, black) }
    case .blink, .closed: for x in ex { g.rect(x - 1, ey + 2, 2, 1, black) }
    case .up: for x in ex { g.rect(x, ey - 1, 1, 3, black) }
    case .down: for x in ex { g.rect(x, ey + 1, 1, 3, black) }
    case .downLeft: for x in ex { g.rect(x - 1, ey + 1, 1, 3, black) }
    case .side(let d): for x in ex { g.rect(x + d, ey, 1, 3, black) }
    case .happy: for x in ex { g.dot(x - 1, ey + 2, black); g.dot(x, ey + 1, black); g.dot(x + 1, ey + 2, black) }
    case .cross:
        for x in ex { g.dot(x - 1, ey, black); g.dot(x + 1, ey, black); g.dot(x, ey + 1, black)
                      g.dot(x - 1, ey + 2, black); g.dot(x + 1, ey + 2, black) }
    case .wide: for x in ex { g.rect(x - 1, ey - 1, 2, 4, black); g.dot(x - 1, ey - 1, white) }
    }
    if case .holdPaper(let dy) = p.arms {
        g.rect(3, top + 5 + dy, 6, 1, silver); g.rect(3, top + 7 + dy, 5, 1, silver); g.rect(3, top + 9 + dy, 6, 1, silver)
    }
    drawIcon(&g, p.icon)
    return g
}

/// Frame list and animation map shared by both agent characters.
func characterFrames(_ s: Style, draw: ((Pose) -> Grid)? = nil) -> (frames: [Grid], animations: [(String, [Int], Double, Bool)]) {
    let poses: [Pose] = [
        Pose(),                                                     // 0 idle
        Pose(eyes: .blink),                                         // 1 idle blink
        Pose(eyes: .up, icon: .dots(1)),                            // 2 thinking
        Pose(eyes: .up, icon: .dots(2)),                            // 3
        Pose(eyes: .up, icon: .dots(3)),                            // 4
        Pose(eyes: .down, arms: .type(left: true)),                 // 5 typing
        Pose(eyes: .down, arms: .type(left: false)),                // 6
        Pose(eyes: .down, arms: .type(left: true), icon: .terminal(true)),  // 7 terminal
        Pose(eyes: .down, arms: .type(left: false), icon: .terminal(false)),// 8
        Pose(eyes: .downLeft, arms: .holdPaper(0)),                 // 9 reading
        Pose(eyes: .downLeft, arms: .holdPaper(1)),                 // 10
        Pose(eyes: .side(1), icon: .globe(0)),                      // 11 browsing
        Pose(eyes: .side(-1), icon: .globe(1)),                     // 12
        Pose(eyes: .wide, mouth: 1, arms: .raiseRight),             // 13 waiting
        Pose(eyes: .wide, mouth: 1),                                // 14
        Pose(eyes: .happy, mouth: 2, arms: .up),                    // 15 done
        Pose(eyes: .happy, mouth: 2, arms: .out),                   // 16
        Pose(eyes: .cross, mouth: 3, icon: .sweat(0)),              // 17 error
        Pose(eyes: .cross, mouth: 3, icon: .sweat(1)),              // 18
        Pose(eyes: .closed, mouth: 0, bob: 1, icon: .z(1)),         // 19 sleeping
        Pose(eyes: .closed, mouth: 0, bob: 1, icon: .z(2)),         // 20
        Pose(legs: .walkA),                                         // 21 walk
        Pose(legs: .stand, bob: -1),                                // 22
        Pose(legs: .walkB),                                         // 23
        Pose(eyes: .side(1), icon: .plane(0)),                      // 24 delegating
        Pose(eyes: .side(1), icon: .plane(2)),                      // 25
    ]
    let animations: [(String, [Int], Double, Bool)] = [
        ("idle", [0, 0, 0, 1], 4, true),
        ("thinking", [2, 3, 4, 3], 3, true),
        ("typing", [5, 6], 8, true),
        ("terminal", [7, 8], 4, true),
        ("reading", [9, 9, 10], 2, true),
        ("browsing", [11, 12], 2, true),
        ("delegating", [24, 25], 3, true),
        ("waiting", [13, 14], 3, true),
        ("done", [15, 16], 4, true),
        ("error", [17, 18], 4, true),
        ("sleeping", [19, 20], 1, true),
        ("enter", [21, 22, 23, 22], 8, true),
        ("leave", [21, 22, 23, 22], 8, true),
    ]
    return (poses.map { draw?($0) ?? character(s, $0) }, animations)
}

// MARK: - Room tiles

func tiles() -> [(String, Grid)] {
    var out: [(String, Grid)] = []

    var wall = Grid(16, 16)
    wall.rect(0, 0, 16, 16, lavender)
    for (x, y) in [(3, 4), (11, 12)] { wall.dot(x, y, plum) }
    out.append(("wall", wall))

    var skirting = Grid(16, 3)
    skirting.rect(0, 0, 16, 3, slate); skirting.rect(0, 0, 16, 1, silver)
    out.append(("skirting", skirting))

    var floor = Grid(16, 16)
    floor.rect(0, 0, 16, 16, brown)
    // Long horizontal planks: seams every 4 rows, sparse grain, no vertical joints (reads as wood, not brick).
    for y in [3, 7, 11, 15] { floor.rect(0, y, 16, 1, plum) }
    floor.rect(5, 9, 2, 1, orange)
    out.append(("floor", floor))

    var window = Grid(40, 24)
    window.rect(0, 0, 40, 24, white)
    window.rect(2, 2, 36, 19, blue)
    window.round(6, 6, 9, 3, white); window.round(9, 5, 4, 2, white)
    window.round(25, 12, 8, 3, white)
    window.rect(19, 2, 2, 19, white); window.rect(2, 11, 36, 1, white)
    window.rect(0, 21, 40, 3, silver)
    window.outline()
    out.append(("window", window))

    func door(open: Bool) -> Grid {
        var d = Grid(22, 32)
        d.rect(0, 0, 22, 32, slate)
        if open {
            d.rect(2, 2, 18, 30, navy)
            d.rect(2, 2, 4, 30, brown); d.rect(5, 2, 1, 30, plum)
        } else {
            d.rect(2, 2, 18, 30, brown)
            d.rect(4, 4, 14, 10, orange); d.rect(5, 5, 12, 8, brown)
            d.rect(4, 17, 14, 12, orange); d.rect(5, 18, 12, 10, brown)
            d.rect(16, 16, 2, 2, yellow)
        }
        return d
    }
    out.append(("door", door(open: false)))
    out.append(("doorOpen", door(open: true)))

    var plant = Grid(14, 22)
    plant.round(3, 14, 8, 8, orange); plant.rect(2, 14, 10, 2, brown)
    for (x, y, w, h) in [(5, 4, 4, 10), (2, 6, 4, 6), (8, 5, 4, 7), (6, 1, 2, 4), (1, 9, 3, 3), (10, 8, 3, 4)] {
        plant.rect(x, y, w, h, forest)
    }
    for (x, y) in [(6, 6), (3, 8), (9, 7), (7, 2), (10, 10)] { plant.dot(x, y, green) }
    plant.outline()
    out.append(("plant", plant))

    func desk(laptop: Bool) -> Grid {
        var d = Grid(36, 22)
        d.rect(0, 6, 36, 2, orange)            // top surface
        d.rect(0, 8, 36, 6, brown)             // front
        d.rect(2, 14, 2, 8, slate); d.rect(32, 14, 2, 8, slate) // legs
        d.outline()
        d.rect(3, 10, 30, 1, plum)             // drawer line
        d.rect(16, 11, 4, 1, orange)           // handle
        if laptop {
            stamp(&d, 13, 1, 10, 5) { l in
                l.rect(1, 1, 10, 5, silver); l.rect(1, 5, 10, 1, slate); l.dot(5, 3, white); l.dot(6, 3, white)
            }
        } else {
            stamp(&d, 13, 4, 10, 1) { l in l.rect(1, 1, 10, 1, silver) } // closed laptop
        }
        return d
    }
    out.append(("desk", desk(laptop: true)))
    out.append(("deskEmpty", desk(laptop: false)))

    var chair = Grid(20, 14)
    chair.round(0, 0, 20, 14, plum)
    chair.rect(2, 2, 16, 1, lavender)
    chair.outline()
    out.append(("chair", chair))

    func bubble(_ size: Int) -> Grid {
        var b = Grid(14, 16)
        let o = (14 - size) / 2
        b.round(o, o, size, size, white)
        b.rect(4, o + size, 2, 2, white); b.dot(4, o + size + 2, white) // tail
        b.outline()
        b.rect(6, o + 2, 2, size - 6, red)
        b.rect(6, o + size - 3, 2, 1, red)
        return b
    }
    out.append(("bubble", bubble(10)))
    out.append(("bubbleBig", bubble(12)))
    return out
}

/// The "you" character, seen from behind at the front of the room.
func youFrames() -> [Grid] {
    func you(look: Int) -> Grid {
        var g = Grid(32, 32)
        g.round(6, 20, 20, 12, forest)          // shoulders
        g.round(10, 8, 12, 13, peach)           // head
        g.round(10, 7, 12, 11, navy)            // hair (back of head)
        if look != 0 {
            let side = look < 0 ? 10 : 18
            g.rect(side, 11, 4, 7, peach)       // cheek turning toward the agent
        }
        g.outline()
        if look != 0 {
            let eye = look < 0 ? 11 : 20
            g.rect(eye, 12, 1, 2, black)
            g.dot(look < 0 ? 9 : 22, 15, peach)  // nose tip past the outline
        }
        g.rect(15, 21, 2, 3, white)             // collar
        return g
    }
    return [you(look: 0), you(look: -1), you(look: 1)]
}

// MARK: - Output

func writePNG(_ grid: Grid, to url: URL) throws {
    var bytes = [UInt8](repeating: 0, count: grid.w * grid.h * 4)
    for i in 0..<(grid.w * grid.h) where grid.px[i] >= 0 {
        let c = palette[grid.px[i]]
        bytes[i * 4] = UInt8((c >> 16) & 0xFF)
        bytes[i * 4 + 1] = UInt8((c >> 8) & 0xFF)
        bytes[i * 4 + 2] = UInt8(c & 0xFF)
        bytes[i * 4 + 3] = 255
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: grid.w, height: grid.h, bitsPerComponent: 8, bitsPerPixel: 32,
                        bytesPerRow: grid.w * 4, space: space,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "png", code: 1) }
}

func sheet(_ frames: [Grid], columns: Int) -> Grid {
    let fw = frames[0].w, fh = frames[0].h
    let rows = (frames.count + columns - 1) / columns
    var s = Grid(fw * min(columns, frames.count), fh * rows)
    for (i, f) in frames.enumerated() { s.blit(f, (i % columns) * fw, (i / columns) * fh) }
    return s
}

func writeJSON(_ object: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try (String(decoding: data, as: UTF8.self) + "\n").write(to: url, atomically: true, encoding: .utf8)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Resources/Sprites", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let styles = [
    Style(name: "claude-default", hoodie: clay, hoodieShade: clayShade, pants: slate, hair: brown,
          beanie: false, glasses: false,
          variants: [[clay: pink, clayShade: plum], [clay: yellow, clayShade: orange], [clay: green, clayShade: forest]]),
    Style(name: "claude-classic", hoodie: orange, hoodieShade: brown, pants: slate, hair: brown,
          beanie: false, glasses: false,
          variants: [[orange: pink, brown: plum], [orange: yellow, brown: orange], [orange: red, brown: plum]]),
    Style(name: "codex-default", hoodie: blue, hoodieShade: navy, pants: slate, hair: navy,
          beanie: true, glasses: true,
          variants: [[blue: green, navy: forest], [blue: lavender, navy: plum], [blue: silver, navy: slate]]),
]

for style in styles {
    let dir = outDir.appendingPathComponent(style.name, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let (frames, animations) = characterFrames(style, draw: style.name == "claude-default" ? mascot : nil)
    try writePNG(sheet(frames, columns: 8), to: dir.appendingPathComponent("\(style.name).png"))
    var animMap: [String: Any] = [:]
    for (name, list, fps, loop) in animations { animMap[name] = ["frames": list, "fps": fps, "loop": loop] }
    let variants = style.variants.map { map in
        Dictionary(uniqueKeysWithValues: map.map { (hex($0.key), hex($0.value)) })
    }
    try writeJSON(["name": style.name, "frameSize": [32, 32], "image": "\(style.name).png",
                   "animations": animMap, "variants": variants],
                  to: dir.appendingPathComponent("\(style.name).json"))
}

// Room atlas: tiles packed left to right in one row.
let roomTiles = tiles()
var atlas = Grid(roomTiles.reduce(0) { $0 + $1.1.w + 1 }, roomTiles.map(\.1.h).max()!)
var rects: [String: [Int]] = [:]
var cursor = 0
for (name, tile) in roomTiles {
    atlas.blit(tile, cursor, 0)
    rects[name] = [cursor, 0, tile.w, tile.h]
    cursor += tile.w + 1
}
let roomDir = outDir.appendingPathComponent("room", isDirectory: true)
try FileManager.default.createDirectory(at: roomDir, withIntermediateDirectories: true)
try writePNG(atlas, to: roomDir.appendingPathComponent("room.png"))
try writeJSON(["name": "room", "image": "room.png", "tiles": rects], to: roomDir.appendingPathComponent("room.json"))

let youDir = outDir.appendingPathComponent("you", isDirectory: true)
try FileManager.default.createDirectory(at: youDir, withIntermediateDirectories: true)
try writePNG(sheet(youFrames(), columns: 3), to: youDir.appendingPathComponent("you.png"))
try writeJSON(["name": "you", "frameSize": [32, 32], "image": "you.png",
               "animations": ["idle": ["frames": [0], "fps": 1, "loop": true],
                              "lookLeft": ["frames": [1], "fps": 1, "loop": true],
                              "lookRight": ["frames": [2], "fps": 1, "loop": true]]],
              to: youDir.appendingPathComponent("you.json"))

print("Wrote sprites to \(outDir.path)")
