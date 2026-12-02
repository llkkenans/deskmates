import AppKit
import DeskmatesCore
import Sparkle
import os

/// Sparkle 2 wrapper. Updates come from the appcast in `SUFeedURL` and must carry an EdDSA
/// signature matching `SUPublicEDKey`, so no Apple Developer ID is involved.
///
/// Sparkle can only replace the app in a writable place such as /Applications, so updates
/// are switched off when Deskmates runs from the DMG or a translocated (quarantined) path.
@MainActor
final class Updater: NSObject {
    private let controller: SPUStandardUpdaterController
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "updates")

    /// Why updates are unavailable right now (nil when they work).
    let unavailableReason: String?

    override init() {
        unavailableReason = Self.checkLocation()
        // Don't start the updater from the DMG: it would only fail to replace the app.
        controller = SPUStandardUpdaterController(startingUpdater: unavailableReason == nil,
                                                  updaterDelegate: nil, userDriverDelegate: nil)
        super.init()
        if let unavailableReason {
            log.info("updates off: \(unavailableReason, privacy: .public)")
        }
    }

    var canCheck: Bool { unavailableReason == nil && controller.updater.canCheckForUpdates }

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    func checkForUpdates() {
        guard unavailableReason == nil else { return NSSound.beep() }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    /// Menu item; the status menu sets `isEnabled` from `canCheck` each time it opens.
    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Check for Updates…"), action: #selector(checkFromMenu), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func checkFromMenu() { checkForUpdates() }

    private static func checkLocation() -> String? {
        let path = Bundle.main.bundlePath
        if path.contains("/AppTranslocation/") {
            return String(localized: "Move Deskmates to Applications to get updates.")
        }
        if path.hasPrefix("/Volumes/") {
            return String(localized: "Deskmates is running from the disk image. Drag it to Applications to get updates.")
        }
        #if DEBUG
        return String(localized: "Updates are off in debug builds.")
        #else
        return nil
        #endif
    }
}
