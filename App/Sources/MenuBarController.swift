import AppKit

/// Owns the status item. AppKit rather than `MenuBarExtra` so the icon can be a
/// full-colour (non-template) pixel image.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem

    override init() {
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

        let header = NSMenuItem(title: "No agents yet", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Deskmates",
                              action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }
}
