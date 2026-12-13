import SwiftUI

/// Settings window: menu bar composition, behavior and playback sources.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: Coordinator

    var body: some View {
        Form {
            Section("Menu Bar") {
                Toggle("Cover art", isOn: $settings.showArtwork)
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
                Toggle("Audio visualizer", isOn: $settings.showVisualizer)
                Text("Every element can be combined freely. With everything off the item shows a waveform symbol.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Behavior") {
                Toggle("Hide menu bar item when no track is loaded", isOn: $settings.autoHide)
                Text("Reopen MenuBarPlayer from Finder or Launchpad to reach Settings while the item is hidden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sources") {
                Toggle("System Now Playing (Plexamp, IINA, VLC, QuickTime, browsers)", isOn: $settings.mediaRemoteEnabled)
                sourceError(.mediaRemote)
                Toggle("Spotify (AppleScript)", isOn: $settings.spotifyEnabled)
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
                sourceError(.appleMusic)
                Toggle("MPD server (TCP)", isOn: $settings.mpdEnabled)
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
                Text("Now Playing reads the system session through a bundled helper based on mediaremote-adapter (BSD 3-Clause, see Vendor/mediaremote-adapter/LICENSE), so every app that publishes to it works, including Plexamp, IINA, VLC and QuickTime. Spotify is located automatically by bundle identifier or known install paths; the Finder picker appears only if that fails, and the choice is remembered. The first control request to Spotify or Music asks macOS for automation permission; approve it once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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