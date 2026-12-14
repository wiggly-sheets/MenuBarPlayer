import AppKit

let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
// LSUIElement in Info.plist makes this an agent; setting .accessory here
// gives menu bar items no height on macOS 27, so Thaw can't place them.
application.run()
