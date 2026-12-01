import AppKit
import DeskmatesCore
import os

/// Brings a session's terminal forward. The MVP activates the app; a precise tab/pane jumper
/// (AppleScript for Terminal/iTerm2, tmux select-pane, ...) can implement this later.
@MainActor
protocol TerminalFocuser {
    /// Returns false when it could not find anything to bring forward.
    func focus(_ session: Session) -> Bool
}

@MainActor
struct AppActivationFocuser: TerminalFocuser {
    private let log = Logger(subsystem: Deskmates.logSubsystem, category: "jump")

    func focus(_ session: Session) -> Bool {
        guard let bundleID = TerminalApps.bundleIdentifier(for: session.terminal) else {
            log.info("no terminal known for \(session.id.description, privacy: .public)")
            return false
        }
        // openApplication activates reliably from a background (menu bar) app on macOS 14+,
        // where NSRunningApplication.activate() is only a polite request.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            log.info("terminal app \(bundleID, privacy: .public) is not installed")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return true
    }
}
