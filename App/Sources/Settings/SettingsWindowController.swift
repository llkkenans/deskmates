import AppKit
import SwiftUI

/// AppKit-hosted settings window. A menu-bar-only app cannot reliably open the SwiftUI
/// `Settings` scene from an NSMenu on macOS 14+, so we host the same SwiftUI content here.
@MainActor
final class SettingsWindowController {
    private let hooks: HookManager
    private var window: NSWindow?

    init(hooks: HookManager) {
        self.hooks = hooks
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: AgentsSettingsView(hooks: hooks)
                .frame(minWidth: 520, idealWidth: 560, minHeight: 360, idealHeight: 420))
            let window = NSWindow(contentViewController: host)
            window.title = "Deskmates Settings"
            window.styleMask.insert(.resizable)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("DeskmatesSettings")
            if !window.setFrameUsingName("DeskmatesSettings") { window.center() }
            self.window = window
        }
        hooks.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
