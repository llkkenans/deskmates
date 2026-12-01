import SwiftUI

@main
struct DeskmatesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Menu bar only (LSUIElement). The Settings scene is filled in M6.
        Settings {
            Text("Settings arrive in M6.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(40)
        }
    }
}
