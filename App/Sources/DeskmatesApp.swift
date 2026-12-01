import SwiftUI

@main
struct DeskmatesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Settings live in an AppKit-hosted window (SettingsWindowController) because a menu
        // bar app cannot reliably open this scene. With "Show in Dock" on, the app menu's
        // Settings… command is routed to that window too.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { appDelegate.showSettings() }
                        .keyboardShortcut(",")
                }
            }
    }
}
