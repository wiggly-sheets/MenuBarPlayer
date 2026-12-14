import SwiftUI

// LSUIElement in Info.plist makes this an agent app. Do not set an
// activation policy here: on macOS 27 that gives menu bar items no
// height, so Thaw cannot place them.
@main
struct MenuBarPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
                .environmentObject(appDelegate.settings)
                .environmentObject(appDelegate.coordinator)
                .environmentObject(appDelegate.analyzer)
        }
    }
}
