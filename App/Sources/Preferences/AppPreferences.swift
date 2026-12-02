import AppKit
import DeskmatesCore
import os
import ServiceManagement

/// UserDefaults keys shared by Settings (@AppStorage) and the controllers.
enum PrefKey {
    static let showInDock = "app.showInDock"
    static let notifications = "notifications.enabled"
    static let soundsEnabled = "sounds.enabled"
    static let soundsVolume = "sounds.volume"
    static func agentEnabled(_ agent: Deskmates.Agent) -> String { "agent.\(agent.rawValue).enabled" }
}

@MainActor
enum AppPreferences {
    private static let defaults = UserDefaults.standard

    /// On by default: the app shows a Dock icon unless the user turns it off.
    static var showInDock: Bool { defaults.object(forKey: PrefKey.showInDock) as? Bool ?? true }

    static func isEnabled(_ agent: Deskmates.Agent) -> Bool {
        defaults.object(forKey: PrefKey.agentEnabled(agent)) as? Bool ?? true
    }

    /// Dock icon on/off. The bundle starts as LSUIElement; this switches to a regular app.
    static func applyDockPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }
}

/// Launch at login through `SMAppService.mainApp` (macOS 13+). Works for an ad-hoc signed
/// app; macOS shows a "Login Item Added" notification the first time.
@MainActor
enum LoginItem {
    private static let log = Logger(subsystem: Deskmates.logSubsystem, category: "login")

    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }

    /// The registration points at this copy of the app, so it should live in /Applications.
    static var isInApplications: Bool {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        log.info("launch at login \(enabled ? "on" : "off", privacy: .public) -> status \(String(describing: status.rawValue), privacy: .public)")
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
