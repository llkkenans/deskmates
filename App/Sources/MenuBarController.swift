import AppKit

/// Owns the status item. AppKit rather than `MenuBarExtra` so the icon can be a
/// full-colour (non-template) pixel image.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let eventLog: EventLog
    private let showEventLog: () -> Void
    private let showSettings: () -> Void
    private let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    init(eventLog: EventLog, showEventLog: @escaping () -> Void, showSettings: @escaping () -> Void) {
        self.eventLog = eventLog
        self.showEventLog = showEventLog
        self.showSettings = showSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = PixelIcon.face()
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("Deskmates")
            button.toolTip = "Deskmates"
        }
        statusItem.menu = makeMenu()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let logItem = NSMenuItem(title: "Event Log…", action: #selector(openEventLog), keyEquivalent: "l")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quit = NSMenuItem(title: "Quit Deskmates",
                              action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    // Refresh lazily when the menu opens instead of observing continuously.
    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            let pending = eventLog.pendingCount
            header.title = pending > 0
                ? "\(pending) request\(pending == 1 ? "" : "s") waiting"
                : "Bridge: \(eventLog.bridgeStatus)"
        }
    }

    @objc private func openEventLog() {
        showEventLog()
    }

    @objc private func openSettings() {
        showSettings()
    }
}
