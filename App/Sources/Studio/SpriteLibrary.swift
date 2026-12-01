import AppKit
import CoreServices
import DeskmatesCore
import ImageIO
import os

/// A character ready to draw: validated manifest, sheet, and frames sliced per palette variant.
final class LoadedCharacter {
    let character: SpriteCharacter
    let sheet: CGImage
    let source: URL
    private var framesByVariant: [Int: [CGImage]] = [:]

    init(character: SpriteCharacter, sheet: CGImage, source: URL) {
        self.character = character
        self.sheet = sheet
        self.source = source
    }

    /// Frames for a palette variant (0 = original). Sliced once, then cached.
    func frames(variant: Int) -> [CGImage] {
        if let cached = framesByVariant[variant] { return cached }
        let image = variant == 0 ? sheet : (Recolor.variant(sheet, index: variant, maps: character.variants) ?? sheet)
        let frames = character.frameRects.map { r in
            image.cropping(to: CGRect(x: r.x, y: r.y, width: r.w, height: r.h)) ?? image
        }
        framesByVariant[variant] = frames
        return frames
    }

    func frame(variant: Int, candidates: [String], elapsed: TimeInterval) -> CGImage? {
        let (_, animation) = character.animation(candidates)
        let frames = frames(variant: variant)
        let index = animation.frameIndex(elapsed: elapsed)
        return index < frames.count ? frames[index] : nil
    }
}

/// Room tiles, cropped from the atlas once.
struct RoomTiles {
    private var tiles: [String: CGImage] = [:]

    init?(atlas: CGImage, manifest: TileAtlasManifest) {
        for name in manifest.tiles.keys {
            guard let r = manifest.rect(name),
                  let tile = atlas.cropping(to: CGRect(x: r.x, y: r.y, width: r.w, height: r.h)) else { continue }
            tiles[name] = tile
        }
        if tiles.isEmpty { return nil }
    }

    subscript(name: String) -> CGImage? { tiles[name] }
}

/// Built-in sprites (app bundle) plus the user's folder
/// `~/Library/Application Support/Deskmates/Characters/<name>/`. A user folder with the same
/// name as a built-in one wins, so copying a built-in and editing it shows up immediately.
@MainActor
final class SpriteLibrary {
    static let reservedNames: Set<String> = ["room", "you"]

    private(set) var characters: [String: LoadedCharacter] = [:]
    private(set) var room: RoomTiles?
    private(set) var you: LoadedCharacter?
    /// Problems from the last load, for logs and (later) Settings.
    private(set) var problems: [String] = []
    var onReload: (() -> Void)?

    let userDirectory: URL
    private let builtInDirectory: URL?
    private var watcher: DirectoryWatcher?
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "sprites")

    init(paths: DeskmatesPaths = DeskmatesPaths()) {
        userDirectory = paths.charactersDirectory
        builtInDirectory = Bundle.main.resourceURL?.appendingPathComponent("Sprites", isDirectory: true)
        // Exists from the start so it can be watched; empty means "built-ins only".
        try? FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        reload()
        startWatching()
    }

    var characterNames: [String] {
        characters.keys.filter { !Self.reservedNames.contains($0) }.sorted()
    }

    func character(named name: String, agent: Deskmates.Agent) -> LoadedCharacter? {
        characters[name] ?? characters["\(agent.rawValue)-default"] ?? characters.values.first
    }

    func reload() {
        var loaded: [String: LoadedCharacter] = [:]
        var problems: [String] = []
        for directory in [builtInDirectory, userDirectory].compactMap({ $0 }) {
            let folders = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let name = folder.lastPathComponent
                if name == "room" { continue }
                do {
                    loaded[name] = try Self.loadCharacter(in: folder)
                } catch {
                    problems.append("\(name): \(error)")
                }
            }
        }
        for name in loaded.keys.sorted() {
            for warning in loaded[name]!.character.warnings { problems.append("\(name): \(warning)") }
        }
        characters = loaded
        you = loaded["you"]
        room = Self.loadRoom(in: [userDirectory, builtInDirectory].compactMap { $0 })
        self.problems = problems
        for problem in problems { log.error("sprite problem: \(problem, privacy: .public)") }
        log.info("loaded \(loaded.count) sprite sets")
        onReload?()
    }

    /// Creates the user folder. If it is empty, copies the built-in characters in as a starting point.
    func prepareUserFolder() -> URL {
        let fm = FileManager.default
        try? fm.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let existing = (try? fm.contentsOfDirectory(atPath: userDirectory.path))?.filter { !$0.hasPrefix(".") } ?? []
        if existing.isEmpty, let builtIn = builtInDirectory {
            for name in ["claude-default", "codex-default"] {
                try? fm.copyItem(at: builtIn.appendingPathComponent(name), to: userDirectory.appendingPathComponent(name))
            }
            let readme = """
            Deskmates characters

            Each folder is one character: <name>.json + the PNG sprite sheet it names.
            A folder with the same name as a built-in character replaces it.
            Save a file and the studio updates within a second; no restart needed.
            Full guide: docs/MAKING_SPRITES.md in the Deskmates source.

            """
            try? readme.write(to: userDirectory.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        }
        startWatching()
        return userDirectory
    }

    // MARK: - Loading

    enum LoadError: Error, CustomStringConvertible {
        case noManifest, unreadableImage(String)
        var description: String {
            switch self {
            case .noManifest: "no .json manifest in the folder"
            case .unreadableImage(let name): "cannot read image \(name)"
            }
        }
    }

    private static func manifestURL(in folder: URL) -> URL? {
        let preferred = folder.appendingPathComponent("\(folder.lastPathComponent).json")
        if FileManager.default.fileExists(atPath: preferred.path) { return preferred }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.path < $1.path }.first
    }

    static func loadCharacter(in folder: URL) throws -> LoadedCharacter {
        guard let manifestURL = manifestURL(in: folder) else { throw LoadError.noManifest }
        let manifest = try SpriteManifest.decode(Data(contentsOf: manifestURL))
        let imageName = manifest.image ?? manifest.meta?.image ?? ""
        let imageURL = folder.appendingPathComponent(imageName)
        guard let image = loadImage(imageURL) else { throw LoadError.unreadableImage(imageName) }
        let character = try SpriteCharacter(manifest: manifest, fallbackName: folder.lastPathComponent,
                                            imageWidth: image.width, imageHeight: image.height)
        return LoadedCharacter(character: character, sheet: image, source: folder)
    }

    private static func loadRoom(in directories: [URL]) -> RoomTiles? {
        for directory in directories {
            let folder = directory.appendingPathComponent("room", isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("room.json")),
                  let manifest = try? JSONDecoder().decode(TileAtlasManifest.self, from: data),
                  let atlas = loadImage(folder.appendingPathComponent(manifest.image)),
                  let tiles = RoomTiles(atlas: atlas, manifest: manifest) else { continue }
            return tiles
        }
        return nil
    }

    /// Decodes without caching so a replaced file is read fresh.
    private static func loadImage(_ url: URL) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private func startWatching() {
        guard watcher == nil, FileManager.default.fileExists(atPath: userDirectory.path) else { return }
        watcher = DirectoryWatcher(url: userDirectory) { [weak self] in self?.reload() }
    }
}

/// Palette swaps for duplicate sessions of the same agent.
enum Recolor {
    static func variant(_ image: CGImage, index: Int, maps: [[String: String]]) -> CGImage? {
        guard var pixels = Pixels(image) else { return nil }
        if !maps.isEmpty {
            let map = maps[(index - 1) % maps.count]
            let table = Dictionary(map.compactMap { k, v in
                rgb(k).flatMap { from in rgb(v).map { (from, $0) } }
            }, uniquingKeysWith: { a, _ in a })
            pixels.replace(table)
            // More duplicates than maps: rotate hue on top so they still differ.
            if index > maps.count { pixels.rotateHue(Double((index - 1) / maps.count) * 0.17) }
        } else {
            pixels.rotateHue(Double(index) * 0.23)
        }
        return pixels.image()
    }

    static func rgb(_ hex: String) -> UInt32? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return value
    }

    struct Pixels {
        let width: Int, height: Int
        var bytes: [UInt8]

        init?(_ image: CGImage) {
            width = image.width; height = image.height
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .none
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            if !drawn { return nil }
        }

        mutating func replace(_ table: [UInt32: UInt32]) {
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] == 255 {
                let key = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
                if let to = table[key] {
                    bytes[i] = UInt8(to >> 16 & 0xFF); bytes[i + 1] = UInt8(to >> 8 & 0xFF); bytes[i + 2] = UInt8(to & 0xFF)
                }
            }
        }

        /// Rotates saturated colours only, so outlines, greys and (mostly) skin stay put.
        mutating func rotateHue(_ amount: Double) {
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] == 255 {
                let color = NSColor(srgbRed: CGFloat(bytes[i]) / 255, green: CGFloat(bytes[i + 1]) / 255,
                                    blue: CGFloat(bytes[i + 2]) / 255, alpha: 1)
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                guard s > 0.45 else { continue }
                let rotated = NSColor(hue: (h + amount).truncatingRemainder(dividingBy: 1), saturation: s,
                                      brightness: b, alpha: 1).usingColorSpace(.sRGB)!
                bytes[i] = UInt8((rotated.redComponent * 255).rounded())
                bytes[i + 1] = UInt8((rotated.greenComponent * 255).rounded())
                bytes[i + 2] = UInt8((rotated.blueComponent * 255).rounded())
            }
        }

        func image() -> CGImage? {
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }
}

/// FSEvents on a folder tree, coalesced, delivered on the main queue. Catches in-place
/// overwrites and atomic replaces alike.
final class DirectoryWatcher: @unchecked Sendable { // events arrive on the main queue only
    private var stream: FSEventStreamRef?
    private let handler: @MainActor () -> Void

    init(url: URL, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.handler() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
