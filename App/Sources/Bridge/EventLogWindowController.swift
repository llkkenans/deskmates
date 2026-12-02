import AppKit
import SwiftUI

@MainActor
final class EventLogWindowController {
    private let log: EventLog
    private var window: NSWindow?

    init(log: EventLog) {
        self.log = log
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: EventLogView(log: log))
            let window = NSWindow(contentViewController: host)
            window.title = String(localized: "Event Log")
            window.setContentSize(NSSize(width: 820, height: 520))
            window.styleMask.insert([.resizable, .miniaturizable])
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("DeskmatesEventLog")
            if !window.setFrameUsingName("DeskmatesEventLog") { window.center() }
            self.window = window
        }
        // Menu bar apps must activate explicitly for a window to come forward.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
