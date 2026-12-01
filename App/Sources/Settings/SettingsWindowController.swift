import AppKit
import SwiftUI

/// AppKit-hosted settings window. A menu-bar-only app cannot reliably open the SwiftUI
/// `Settings` scene from an NSMenu on macOS 14+, so we host the same SwiftUI content here.
@MainActor
final class SettingsWindowController {
    private let context: SettingsContext
    private var window: NSWindow?

    init(context: SettingsContext) {
        self.context = context
    }

    func show(tab: SettingsTab? = nil) {
        if let tab { context.navigation.tab = tab }
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(context: context, navigation: context.navigation)
                .frame(minWidth: 560, idealWidth: 600, minHeight: 460, idealHeight: 520))
            let window = NSWindow(contentViewController: host)
            window.title = "Deskmates Settings"
            window.styleMask.insert(.resizable)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("DeskmatesSettings")
            if !window.setFrameUsingName("DeskmatesSettings") { window.center() }
            self.window = window
        }
        context.hooks.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
