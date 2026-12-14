import SwiftUI

// LSUIElement in Info.plist makes this an agent; setting .accessory
// programmatically gives menu bar items no height on macOS 27, so
// Thaw can't place them. Do not set an activation policy here.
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
