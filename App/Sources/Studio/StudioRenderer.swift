import CoreGraphics
import DeskmatesCore
import Foundation

/// Composes one scene frame at the fixed logical resolution (192x108, 1 px per scene pixel).
/// The view scales the result by an integer factor with nearest-neighbour filtering.
@MainActor
struct StudioRenderer {
    let library: SpriteLibrary
    let characterName: (Deskmates.Agent) -> String

    struct Frame: Equatable {
        /// Everything that decides the picture; equal signatures mean an identical image.
        var signature: [Int]
    }

    /// Returns the signature of what would be drawn, without drawing (cheap; runs every tick).
    func signature(scene: StudioScene, now: Date, reduceMotion: Bool) -> Frame {
        var s: [Int] = [scene.isDoorOpen(at: now) ? 1 : 0, scene.youFacing(), bubblePulse(now, reduceMotion)]
        for actor in scene.actors {
            let p = actor.position(at: now)
            s += [actor.desk, p.x, p.y, actor.variant, frameIndex(actor, now) ?? -1, actor.isWalking ? 1 : 0]
            if case .waiting = actor.state { s.append(7) }
        }
        return Frame(signature: s)
    }

    func render(scene: StudioScene, now: Date, reduceMotion: Bool) -> CGImage? {
        let W = StudioLayout.width, H = StudioLayout.height
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(false)

        /// Draws with the top-left corner at (x, y) in scene pixels (y grows downward).
        func draw(_ image: CGImage?, _ x: Int, _ y: Int) {
            guard let image else { return }
            ctx.draw(image, in: CGRect(x: x, y: H - y - image.height, width: image.width, height: image.height))
        }
        let room = library.room

        // Back wall, skirting, floor.
        for y in stride(from: 0, to: StudioLayout.wallBottom, by: 16) {
            for x in stride(from: 0, to: W, by: 16) { draw(room?["wall"], x, y) }
        }
        for x in stride(from: 0, to: W, by: 16) { draw(room?["skirting"], x, StudioLayout.wallBottom) }
        for y in stride(from: StudioLayout.floorTop, to: H, by: 16) {
            for x in stride(from: 0, to: W, by: 16) { draw(room?["floor"], x, y) }
        }
        draw(room?["window"], StudioLayout.windowX, StudioLayout.windowY)
        draw(room?[scene.isDoorOpen(at: now) ? "doorOpen" : "door"], StudioLayout.doorX, StudioLayout.doorY)
        draw(room?["plant"], StudioLayout.plantX, StudioLayout.plantY)

        // Desks, back to front: chair, seated character, desk.
        let seated = Dictionary(scene.actors.filter { !$0.isWalking }.map { ($0.desk, $0) }, uniquingKeysWith: { a, _ in a })
        for desk in 0..<StudioLayout.deskCount {
            let seatX = StudioLayout.seatX(desk)
            draw(room?["chair"], seatX + 6, StudioLayout.seatY + 14)
            if let actor = seated[desk] {
                draw(image(actor, now), seatX, StudioLayout.seatY)
            }
            draw(room?[seated[desk] == nil ? "deskEmpty" : "desk"], StudioLayout.deskX(desk), StudioLayout.deskY)
        }
        // Speech bubbles for characters that need me.
        for actor in seated.values {
            guard case .waiting = actor.state else { continue }
            let big = bubblePulse(now, reduceMotion) == 1
            draw(room?[big ? "bubbleBig" : "bubble"], StudioLayout.seatX(actor.desk) + 19, StudioLayout.seatY - 8)
        }

        // Walkers pass in front of the desks.
        for actor in scene.actors.filter(\.isWalking).sorted(by: { $0.position(at: now).x < $1.position(at: now).x }) {
            let p = actor.position(at: now)
            var image = image(actor, now)
            // Walking out borrows the walk-in frames mirrored, unless the sheet has its own `leave`.
            if actor.phase == .walkingOut, animationName(actor) != "leave", let source = image {
                image = mirrored(source)
            }
            draw(image, p.x, p.y)
        }

        // You, at the front, turning toward whoever waits.
        if let you = library.you {
            let facing = scene.youFacing()
            let name = facing < 0 ? "lookLeft" : facing > 0 ? "lookRight" : "idle"
            draw(you.frame(variant: 0, candidates: [name], elapsed: 0), StudioLayout.youX, StudioLayout.youY)
        }
        return ctx.makeImage()
    }

    // MARK: -

    private func image(_ actor: StudioActor, _ now: Date) -> CGImage? {
        guard let character = library.character(named: characterName(actor.agent), agent: actor.agent) else { return nil }
        return character.frame(variant: actor.variant, candidates: actor.animationCandidates,
                               elapsed: elapsed(actor, now))
    }

    private func animationName(_ actor: StudioActor) -> String? {
        library.character(named: characterName(actor.agent), agent: actor.agent)?
            .character.animation(actor.animationCandidates).name
    }

    private func frameIndex(_ actor: StudioActor, _ now: Date) -> Int? {
        guard let character = library.character(named: characterName(actor.agent), agent: actor.agent) else { return nil }
        return character.character.animation(actor.animationCandidates).animation.frameIndex(elapsed: elapsed(actor, now))
    }

    /// Sleeping characters hold their first frame, so the scene can stop animating entirely.
    private func elapsed(_ actor: StudioActor, _ now: Date) -> TimeInterval {
        if !actor.isWalking, actor.state == .sleeping { return 0 }
        return now.timeIntervalSince(actor.animationStart)
    }

    private func bubblePulse(_ now: Date, _ reduceMotion: Bool) -> Int {
        reduceMotion ? 0 : Int(now.timeIntervalSinceReferenceDate * 2) % 2
    }

    private func mirrored(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.translateBy(x: CGFloat(image.width), y: 0)
        ctx.scaleBy(x: -1, y: 1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}
