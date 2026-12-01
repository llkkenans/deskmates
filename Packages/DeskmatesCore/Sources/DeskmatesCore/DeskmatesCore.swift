import Foundation

/// Shared constants used by the app and the hook helper.
public enum Deskmates {
    /// Wire protocol version for app <-> helper messages.
    public static let protocolVersion = 1

    /// `os.Logger` subsystem.
    public static let logSubsystem = "app.deskmates"

    public enum Agent: String, Codable, Sendable, CaseIterable {
        case claude
        case codex
    }
}

/// Well-known filesystem locations. Everything lives under
/// `~/Library/Application Support/Deskmates/`.
public struct DeskmatesPaths: Sendable {
    public let supportDirectory: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        supportDirectory = home
            .appendingPathComponent("Library/Application Support/Deskmates", isDirectory: true)
    }

    public var runDirectory: URL { supportDirectory.appendingPathComponent("run", isDirectory: true) }
    public var socketURL: URL { runDirectory.appendingPathComponent("bridge.sock") }
    public var binDirectory: URL { supportDirectory.appendingPathComponent("bin", isDirectory: true) }
    public var installedHookURL: URL { binDirectory.appendingPathComponent("deskmates-hook") }
    public var charactersDirectory: URL { supportDirectory.appendingPathComponent("Characters", isDirectory: true) }
}
