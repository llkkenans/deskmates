import DeskmatesCore
import Foundation
import os

/// Keeps a copy of `deskmates-hook` at a stable path
/// (`~/Library/Application Support/Deskmates/bin/deskmates-hook`), so hook commands keep
/// working when the app is moved or renamed.
enum HelperInstaller {
    private static let log = Logger(subsystem: Deskmates.logSubsystem, category: "hooks")

    static var bundledURL: URL {
        Bundle.main.bundleURL.appending(path: "Contents/Helpers/deskmates-hook")
    }

    static func installedURL(_ paths: DeskmatesPaths = DeskmatesPaths()) -> URL {
        paths.installedHookURL
    }

    /// Copies the bundled helper if the installed copy is missing or differs.
    /// Atomic rename: a helper that is running right now keeps its old file.
    @discardableResult
    static func installOrUpdate(_ paths: DeskmatesPaths = DeskmatesPaths()) throws -> Bool {
        let fm = FileManager.default
        let source = bundledURL
        let dest = paths.installedHookURL
        let sourceData = try Data(contentsOf: source)
        if let existing = try? Data(contentsOf: dest), existing == sourceData { return false }

        try fm.createDirectory(at: paths.binDirectory, withIntermediateDirectories: true)
        let temp = paths.binDirectory.appending(path: ".deskmates-hook.\(UUID().uuidString)")
        try sourceData.write(to: temp)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temp.path)
        if rename(temp.path, dest.path) != 0 {
            let message = String(cString: strerror(errno))
            try? fm.removeItem(at: temp)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Could not install helper: \(message)"])
        }
        log.info("installed helper at \(dest.path, privacy: .public)")
        return true
    }

    /// On launch: refresh the copy only if the user installed hooks before.
    static func refreshIfInstalled(_ paths: DeskmatesPaths = DeskmatesPaths()) {
        guard FileManager.default.fileExists(atPath: paths.installedHookURL.path) else { return }
        do { try installOrUpdate(paths) } catch {
            log.error("helper refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
