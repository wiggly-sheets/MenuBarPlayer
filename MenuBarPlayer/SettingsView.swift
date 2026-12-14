import SwiftUI

/// Settings window: behavior, menu bar composition, popover and playback sources.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: Coordinator

    @State private var recordingShortcut = false
    @State private var shortcutMonitor: Any?

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                    .help("Opens MenuBarPlayer automatically when you log in, so the menu bar item (or your shortcut) is ready without launching it by hand.")
                Toggle("Show menu bar item", isOn: $settings.showMenuBarItem)
                    .help("Turn off to remove the item from the menu bar entirely. Open the popover with the shortcut below instead.")
                Toggle("Hide menu bar item when no track is loaded", isOn: $settings.autoHide)
                    .help("Reopen MenuBarPlayer from Finder or Launchpad to reach Settings while the item is hidden.")
                HStack {
                    Text("Popover shortcut")
                    Spacer()
                    if recordingShortcut {
                        Text("Press a key combination…")
                            .foregroundStyle(.secondary)
                        Button("Cancel") { stopShortcutRecording() }
                    } else if settings.hotKeyKeyCode >= 0 {
                        Text(settings.hotKeyDisplay.isEmpty ? "Set" : settings.hotKeyDisplay)
                            .foregroundStyle(.secondary)
                        Button("Record") { startShortcutRecording() }
                        Button("Clear") {
                            settings.hotKeyDisplay = ""
                            settings.hotKeyKeyCode = -1
                        }
                    } else {
                        Button("Record…") { startShortcutRecording() }
                    }
                }
                .help("Global shortcut that shows or hides the popover, even when the menu bar item is hidden. Needs a modifier key (Command, Control or Option).")
            }

            Section("Menu Bar") {
                Toggle("Cover art", isOn: $settings.showArtwork)
                    .help("Every element can be combined freely with the others. With everything off, the item shows a waveform symbol.")
                Toggle("Track title", isOn: $settings.showTitle)
                Picker("Show", selection: $settings.titleDetail) {
                    ForEach(TitleDetail.allCases) { detail in
                        Text(detail.displayName).tag(detail)
                    }
                }
                .disabled(!settings.showTitle)
                Toggle("Scroll long titles", isOn: $settings.marquee)
                    .disabled(!settings.showTitle)
                Toggle("Transport controls", isOn: $settings.showControls)
                Toggle("Menu bar visualizer", isOn: $settings.menuBarVisualizer)
                Picker("Menu bar visualizer style", selection: $settings.menuBarVisualizerStyle) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!settings.menuBarVisualizer)
                .help("Capsule bars, retro LED columns, a wave, or mirrored bars. Uses the live spectrum, synthesized motion when the audio tap is idle.")
                Picker("Menu bar visualizer color", selection: $settings.menuBarTintMode) {
                    ForEach(VisualizerTintMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(!settings.menuBarVisualizer || settings.menuBarVisualizerStyle == .retro)
                .help("Color for Spectrum, Mirror and Wave; Retro keeps its green, yellow and red segments. Cover art uses the album's dominant color. Accent follows the popover accent color.")
                if settings.menuBarTintMode == .custom, settings.menuBarVisualizerStyle != .retro {
                    ColorPicker("Custom menu bar visualizer color", selection: Binding(
                        get: { AppSettings.color(fromHex: settings.menuBarCustomHex) },
                        set: { settings.menuBarCustomHex = AppSettings.hexString($0) }
                    ))
                    .disabled(!settings.menuBarVisualizer)
                }
            }

            Section("Popover") {
                Picker("Material", selection: $settings.popoverMaterial) {
                    ForEach(PopoverMaterial.allCases) { material in
                        Text(material.displayName).tag(material)
                    }
                }
                .pickerStyle(.segmented)
                .help("Glass is the macOS 26 default. Translucent is the older frosted material. Solid is an opaque window-colored background.")
                Toggle("Tint from artwork", isOn: $settings.adaptiveTint)
                    .help("Tints the popover surface from the album cover. Works with every material; grey covers tint only faintly.")
                Toggle("Popover visualizer", isOn: $settings.popoverVisualizer)
                Picker("Popover visualizer style", selection: $settings.popoverVisualizerStyle) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!settings.popoverVisualizer)
                .help("Style for the visualizer inside the popover, independent of the menu bar visualizer.")
                Picker("Popover visualizer color", selection: $settings.popoverTintMode) {
                    ForEach(VisualizerTintMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(!settings.popoverVisualizer || settings.popoverVisualizerStyle == .retro)
                .help("Color for Spectrum, Mirror and Wave in the popover; Retro keeps its green, yellow and red segments.")
                if settings.popoverTintMode == .custom, settings.popoverVisualizerStyle != .retro {
                    ColorPicker("Custom popover visualizer color", selection: Binding(
                        get: { AppSettings.color(fromHex: settings.popoverCustomHex) },
                        set: { settings.popoverCustomHex = AppSettings.hexString($0) }
                    ))
                    .disabled(!settings.popoverVisualizer)
                }
            Picker("Accent", selection: $settings.accentModeRaw) {
                Text("System").tag("system")
                Text("Custom").tag("custom")
            }
            .pickerStyle(.segmented)
            .help("Slider color in the popover. System follows your macOS accent color.")
            if settings.accentModeRaw == "custom" {
                ColorPicker("Custom accent", selection: Binding(
                    get: { AppSettings.color(fromHex: settings.accentHex) },
                    set: { settings.accentHex = AppSettings.hexString($0) }
                ))
            }
            }

            Section("Sources") {
                Toggle("System Now Playing (Plexamp, IINA, VLC, QuickTime, browsers)", isOn: $settings.mediaRemoteEnabled)
                    .help("Reads the system Now Playing session through a bundled mediaremote-adapter helper (BSD 3-Clause), so Plexamp, IINA, VLC, QuickTime, browsers and Music all work.")
                sourceError(.mediaRemote)
                Toggle("Spotify (AppleScript)", isOn: $settings.spotifyEnabled)
                    .help("Located automatically by bundle identifier or known install paths. The Finder picker appears only if that fails; your choice is remembered. First use asks macOS for automation permission — approve it once.")
                if settings.spotifyEnabled {
                    HStack {
                        Button("Choose Spotify.app…") {
                            AppleScriptSource.chooseSpotifyApp { path in
                                if let path {
                                    settings.spotifyAppPath = path
                                }
                            }
                        }
                        if !settings.spotifyAppPath.isEmpty {
                            Text(settings.spotifyAppPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Clear") {
                                settings.spotifyAppPath = ""
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
                sourceError(.spotify)
                Toggle("Apple Music (AppleScript)", isOn: $settings.musicEnabled)
                    .help("First use asks macOS for automation permission — approve it once.")
                sourceError(.appleMusic)
                Toggle("MPD server (TCP)", isOn: $settings.mpdEnabled)
                    .help("Connects to an MPD server over TCP. Host and port are edited below when enabled.")
                if settings.mpdEnabled {
                    HStack {
                        TextField("Host", text: $settings.mpdHost)
                            .frame(width: 160)
                        TextField("Port", value: $settings.mpdPort, format: .number)
                            .frame(width: 70)
                    }
                    if mpdConfigProblem {
                        Text(mpdConfigProblemText)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                sourceError(.mpd)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .onDisappear { stopShortcutRecording() }
    }

    private func startShortcutRecording() {
        stopShortcutRecording()
        recordingShortcut = true
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels
                Task { @MainActor in stopShortcutRecording() }
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Plain keys and Shift-only combos would hijack typing everywhere.
            guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
                return event
            }
            let display = shortcutDisplay(flags: flags, event: event)
            Task { @MainActor in
                settings.hotKeyModifiers = Int(flags.rawValue)
                settings.hotKeyDisplay = display
                settings.hotKeyKeyCode = Int(event.keyCode)
                stopShortcutRecording()
            }
            return nil
        }
    }

    private func stopShortcutRecording() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
        recordingShortcut = false
    }

    private func shortcutDisplay(flags: NSEvent.ModifierFlags, event: NSEvent) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        let special: [UInt16: String] = [
            49: "Space", 36: "Return", 76: "Return", 48: "Tab", 51: "Delete",
            53: "Escape", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        if let name = special[event.keyCode] {
            return text + name
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        return text + chars.uppercased()
    }

    @ViewBuilder
    private func sourceError(_ id: SourceID) -> some View {
        if let message = coordinator.sourceErrors[id] {
            Text(message)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mpdConfigProblem: Bool {
        settings.mpdHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(1...65535).contains(settings.mpdPort)
    }

    private var mpdConfigProblemText: String {
        if settings.mpdHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Host is empty: the MPD source stays idle until a host is set."
        }
        return "Port must be between 1 and 65535."
    }
}