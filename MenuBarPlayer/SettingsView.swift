import SwiftUI

/// Settings window: menu bar composition, behavior and playback sources.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: Coordinator

    var body: some View {
        Form {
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
            Toggle("Popover visualizer", isOn: $settings.popoverVisualizer)
                Picker("Visualizer style", selection: $settings.visualizerStyle) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!(settings.menuBarVisualizer || settings.popoverVisualizer))
                .help("Capsule bars, retro LED columns, a wave, or mirrored bars. Uses the live spectrum, synthesized motion when the audio tap is idle.")
            }

            Section("Behavior") {
                Toggle("Hide menu bar item when no track is loaded", isOn: $settings.autoHide)
                    .help("Reopen MenuBarPlayer from Finder or Launchpad to reach Settings while the item is hidden.")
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
        .frame(width: 440)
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