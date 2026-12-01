import Foundation

/// Reads and safely writes one agent config file (`~/.claude/settings.json` or
/// `$CODEX_HOME/hooks.json`): backups first, atomic replace, symlinks followed,
/// permissions kept, read-only files refused.
public struct HookFileStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static func claude(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> HookFileStore {
        HookFileStore(url: home.appending(path: ".claude/settings.json"))
    }

    public static func codex(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             environment: [String: String] = ProcessInfo.processInfo.environment) -> HookFileStore {
        let codexHome = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".codex")
        return HookFileStore(url: codexHome.appending(path: "hooks.json"))
    }

    public enum StoreError: Error, CustomStringConvertible, Equatable {
        case readOnly(String)
        case notUTF8(String)
        case io(String)

        public var description: String {
            switch self {
            case .readOnly(let p): "\(p) is read-only. Make it writable, or add the hooks yourself."
            case .notUTF8(let p): "\(p) is not a UTF-8 text file. Deskmates will not change it."
            case .io(let m): m
            }
        }
    }

    /// The real file behind any symlink, so we replace the target and keep the link.
    public var resolvedURL: URL { url.resolvingSymlinksInPath() }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The folder the agent uses (`~/.claude`, `~/.codex`). Missing means "agent not found".
    public var agentDirectoryExists: Bool {
        FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path)
    }

    /// File text, or `nil` if the file does not exist.
    public func read() throws -> String? {
        let target = resolvedURL
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        let data: Data
        do { data = try Data(contentsOf: target) } catch { throw StoreError.io(error.localizedDescription) }
        guard let text = String(data: data, encoding: .utf8) else { throw StoreError.notUTF8(url.path) }
        return text
    }

    public struct WriteResult: Sendable, Equatable {
        public let backupURL: URL?
        public let originalCopyURL: URL?
    }

    /// Writes `text` if it differs from what is on disk. Before replacing an existing file
    /// it makes a timestamped backup and, once ever, a `.deskmates-original` copy.
    @discardableResult
    public func write(_ text: String, now: Date = Date()) throws -> WriteResult? {
        let fm = FileManager.default
        let target = resolvedURL
        let current = try read()
        if current == text { return nil }

        var backup: URL?
        var original: URL?
        var permissions: Int?

        if current != nil {
            guard fm.isWritableFile(atPath: target.path) else { throw StoreError.readOnly(url.path) }
            permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions] as? Int

            let originalURL = target.deletingLastPathComponent()
                .appending(path: target.lastPathComponent + ".deskmates-original")
            if !fm.fileExists(atPath: originalURL.path) {
                do { try fm.copyItem(at: target, to: originalURL) } catch { throw StoreError.io("Backup failed: \(error.localizedDescription)") }
                original = originalURL
            }
            let backupURL = target.deletingLastPathComponent()
                .appending(path: target.lastPathComponent + ".deskmates-backup-" + Self.stamp(now))
            do {
                if fm.fileExists(atPath: backupURL.path) { try fm.removeItem(at: backupURL) }
                try fm.copyItem(at: target, to: backupURL)
            } catch { throw StoreError.io("Backup failed: \(error.localizedDescription)") }
            backup = backupURL
        } else {
            let dir = target.deletingLastPathComponent()
            do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
                throw StoreError.io("Could not create \(dir.path): \(error.localizedDescription)")
            }
        }

        do {
            try Data(text.utf8).write(to: target, options: .atomic)
            if let permissions { try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path) }
        } catch {
            throw StoreError.io("Could not write \(url.path): \(error.localizedDescription)")
        }
        return WriteResult(backupURL: backup, originalCopyURL: original)
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}
