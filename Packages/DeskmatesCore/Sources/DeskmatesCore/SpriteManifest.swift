import Foundation

/// One animation: frame indices into the sheet, played at `fps`.
public struct SpriteAnimation: Codable, Sendable, Equatable {
    public var frames: [Int]
    public var fps: Double
    public var loop: Bool

    public init(frames: [Int], fps: Double, loop: Bool = true) {
        self.frames = frames
        self.fps = fps
        self.loop = loop
    }

    enum CodingKeys: String, CodingKey { case frames, fps, loop }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        frames = try c.decode([Int].self, forKey: .frames)
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 4
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
    }

    /// Which entry of `frames` shows after `elapsed` seconds. Non-looping animations hold
    /// their last frame.
    public func frameIndex(elapsed: TimeInterval) -> Int {
        guard !frames.isEmpty else { return 0 }
        let step = Int((max(0, elapsed) * fps).rounded(.down))
        let position = loop ? step % frames.count : min(step, frames.count - 1)
        return frames[position]
    }
}

public struct PixelRect: Codable, Sendable, Equatable, Hashable {
    public var x: Int, y: Int, w: Int, h: Int
    public init(x: Int, y: Int, w: Int, h: Int) { self.x = x; self.y = y; self.w = w; self.h = h }
}

/// The JSON next to a sprite sheet. Accepts our own format and Aseprite's
/// `--format json-array` export (frames + meta.frameTags), or a mix of both.
public struct SpriteManifest: Decodable, Sendable {
    public var name: String?
    public var frameSize: [Int]?
    public var image: String?
    public var animations: [String: SpriteAnimation]?
    /// Palette swaps for duplicate sessions of the same agent: "#RRGGBB" -> "#RRGGBB".
    public var variants: [[String: String]]?
    public var frames: [AsepriteFrame]?
    public var meta: AsepriteMeta?

    public struct AsepriteFrame: Decodable, Sendable {
        public var frame: PixelRect
        public var duration: Double?
    }

    public struct AsepriteMeta: Decodable, Sendable {
        public var image: String?
        public var frameTags: [Tag]?
        public struct Tag: Decodable, Sendable {
            public var name: String
            public var from: Int
            public var to: Int
            public var direction: String?
        }
    }

    public static func decode(_ data: Data) throws -> SpriteManifest {
        try JSONDecoder().decode(SpriteManifest.self, from: data)
    }
}

/// A validated character: frame rectangles plus animations that only reference real frames.
public struct SpriteCharacter: Sendable, Equatable {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        case missingImage
        case missingFrameLayout
        case badFrameSize
        case noIdle

        public var description: String {
            switch self {
            case .missingImage: "manifest has no \"image\" (or meta.image)"
            case .missingFrameLayout: "manifest needs \"frameSize\" or an Aseprite \"frames\" array"
            case .badFrameSize: "frameSize does not fit the image"
            case .noIdle: "manifest has no usable \"idle\" animation"
            }
        }
    }

    public var name: String
    public var image: String
    public var frameRects: [PixelRect]
    public var animations: [String: SpriteAnimation]
    public var variants: [[String: String]]
    /// Animations that were dropped, with the reason (shown in logs, never fatal).
    public var warnings: [String]

    public var frameSize: (w: Int, h: Int) {
        frameRects.first.map { ($0.w, $0.h) } ?? (0, 0)
    }

    /// Validates `manifest` against the real image size.
    public init(manifest m: SpriteManifest, fallbackName: String, imageWidth: Int, imageHeight: Int) throws {
        guard let image = m.image ?? m.meta?.image, !image.isEmpty else { throw Problem.missingImage }
        name = m.name ?? fallbackName
        self.image = image
        variants = m.variants ?? []
        warnings = []

        if let frames = m.frames, !frames.isEmpty {
            frameRects = frames.map(\.frame)
        } else if let size = m.frameSize, size.count == 2 {
            let (fw, fh) = (size[0], size[1])
            guard fw > 0, fh > 0, fw <= imageWidth, fh <= imageHeight else { throw Problem.badFrameSize }
            let columns = imageWidth / fw, rows = imageHeight / fh
            frameRects = (0..<(columns * rows)).map { PixelRect(x: ($0 % columns) * fw, y: ($0 / columns) * fh, w: fw, h: fh) }
        } else {
            throw Problem.missingFrameLayout
        }
        let inside = frameRects.filter { $0.x >= 0 && $0.y >= 0 && $0.x + $0.w <= imageWidth && $0.y + $0.h <= imageHeight }
        if inside.count != frameRects.count { warnings.append("\(frameRects.count - inside.count) frame(s) outside the image") }

        var animations = m.animations ?? [:]
        if m.animations == nil, let tags = m.meta?.frameTags {
            for tag in tags { animations[tag.name] = Self.animation(from: tag, frames: m.frames ?? []) }
        }

        let count = frameRects.count
        var valid: [String: SpriteAnimation] = [:]
        for (name, animation) in animations {
            if animation.frames.isEmpty {
                warnings.append("\(name): no frames")
            } else if let bad = animation.frames.first(where: { $0 < 0 || $0 >= count }) {
                warnings.append("\(name): frame \(bad) does not exist (sheet has \(count))")
            } else if !(animation.fps > 0 && animation.fps <= 60) {
                warnings.append("\(name): fps must be between 0 and 60")
            } else {
                valid[name] = animation
            }
        }
        guard valid["idle"] != nil else { throw Problem.noIdle }
        self.animations = valid
        warnings.sort()
    }

    /// First animation from `candidates` the sheet has, else idle.
    public func animation(_ candidates: [String]) -> (name: String, animation: SpriteAnimation) {
        for name in candidates { if let a = animations[name] { return (name, a) } }
        return ("idle", animations["idle"]!)
    }

    static func animation(from tag: SpriteManifest.AsepriteMeta.Tag, frames: [SpriteManifest.AsepriteFrame]) -> SpriteAnimation {
        let forward = Array(min(tag.from, tag.to)...max(tag.from, tag.to))
        let list: [Int]
        switch tag.direction {
        case "reverse": list = forward.reversed()
        case "pingpong": list = forward + forward.dropFirst().dropLast().reversed()
        default: list = forward
        }
        let durations = forward.compactMap { $0 < frames.count ? frames[$0].duration : nil }
        let average = durations.isEmpty ? 250 : durations.reduce(0, +) / Double(durations.count)
        let loop = !(tag.name == "enter" || tag.name == "leave")
        return SpriteAnimation(frames: list, fps: average > 0 ? 1000 / average : 4, loop: loop)
    }
}

/// Room tile atlas (`room.json`): named rectangles in one image.
public struct TileAtlasManifest: Decodable, Sendable {
    public var image: String
    public var tiles: [String: [Int]]

    public func rect(_ name: String) -> PixelRect? {
        guard let r = tiles[name], r.count == 4 else { return nil }
        return PixelRect(x: r[0], y: r[1], w: r[2], h: r[3])
    }
}

/// Animation names to try for a session state, most specific first.
public enum AnimationChoice {
    public static func candidates(for state: SessionState) -> [String] {
        switch state {
        case .entering, .idle, .leaving: ["idle"]
        case .thinking: ["thinking"]
        case .working(let kind):
            switch kind {
            case .terminal: ["terminal", "typing"]
            case .typing: ["typing"]
            case .reading: ["reading"]
            case .browsing: ["browsing", "reading"]
            case .delegating: ["delegating", "thinking"]
            case .tool: ["tool", "typing"]
            }
        case .waiting: ["waiting"]
        case .done: ["done"]
        case .error: ["error"]
        case .sleeping: ["sleeping"]
        }
    }

    public static let walkingIn = ["enter", "walk"]
    public static let walkingOut = ["leave", "walk", "enter"]
}
