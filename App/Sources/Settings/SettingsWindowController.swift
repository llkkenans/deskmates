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
                .frame(minWidth: 580, idealWidth: 620, minHeight: 600, idealHeight: 660))
            let window = NSWindow(contentViewController: host)
            window.title = String(localized: "Deskmates Settings")
            window.styleMask.insert(.resizable)
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = Theme.shared.palette.nsInk
            NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { window?.backgroundColor = Theme.shared.palette.nsInk }
            }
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
