import AppKit
import CoreAudio
import Foundation


import SwiftUI



func formatTime(_ interval: TimeInterval?) -> String {
    guard let interval, interval.isFinite, interval >= 0 else { return "0:00" }
    let total = Int(min(interval, 86_400_000))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let seconds = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    }
    return String(format: "%d:%02d", minutes, seconds)
}

/// The popover: artwork, title, visualizer, seek bar and transport controls.
struct PopoverView: View {
    @EnvironmentObject private var coordinator: Coordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var analyzer: SpectrumAnalyzer

    @State private var artworkImage: NSImage?
    @State private var seekValue: Double?
    @State private var volume: Double?
    @State private var volumeDragging = false
    @State private var outputDevices: [AudioOutputDevice] = []
    @State private var currentOutputID: AudioDeviceID?

    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onControlFrames: ([String: CGRect]) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 12) {
            if let track = coordinator.state.track {
                artworkView
                VStack(spacing: 2) {
                    Text(track.title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !track.album.isEmpty {
                        Text(track.album)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if settings.showVisualizer {
                    Group {
                        if analyzer.isRunning {
                            SpectrumBars(bands: analyzer.bands, barCount: 24, height: 36)
                        } else {
                            WaveBars(playing: coordinator.state.isPlaying, barCount: 24, height: 36)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                progressView(track: track)
                volumeView
                transportView
            } else {
                emptyView
            }

            Divider()

            HStack {
                Menu {
                    Button {
                        coordinator.setPreferredSource(nil)
                        settings.preferredSourceRaw = ""
                    } label: {
                        Text(autoSourceTitle)
                    }
                    ForEach(SourceID.allCases, id: \.self) { sourceID in
                        if isSourceEnabled(sourceID) {
                            Button {
                                coordinator.setPreferredSource(sourceID)
                                settings.preferredSourceRaw = sourceID.rawValue
                            } label: {
                                Text(sourceButtonTitle(sourceID))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(coordinator.preferredSource?.displayName ?? coordinator.activeSource?.displayName ?? "Auto")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .help("Switch audio source")
                .background(popFrameReader("popSource"))
                if !outputDevices.isEmpty {
                    Menu {
                        ForEach(outputDevices) { device in
                            Button {
                                AudioOutputDevices.setDefault(device.id)
                                currentOutputID = device.id
                            } label: {
                                Text(outputButtonTitle(device))
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: currentOutput?.symbol ?? "speaker.fill")
                                .font(.system(size: 10))
                            Text(currentOutput?.name ?? "Output")
                                .lineLimit(1)
                                .frame(maxWidth: 110, alignment: .leading)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .help("Switch output device")
                    .background(popFrameReader("popOutput"))
                }
                Spacer()
                Button { onOpenSettings?() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("Settings")
                .background(popFrameReader("popGear"))
                Button { onQuit?() } label: {
                    Image(systemName: "power").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("Quit MenuBarPlayer")
                .background(popFrameReader("popPower"))
            }
        }
        .padding(16)
        .frame(width: 320)
        .coordinateSpace(name: "popRoot")
        .onPreferenceChange(ControlFramesKey.self) { onControlFrames($0) }
        .task(id: coordinator.state.track?.artworkURL) {
            let image = await ArtworkStore.shared.image(for: coordinator.state.track?.artworkURL)
            guard !Task.isCancelled else { return }
            artworkImage = image
        }
        .task {
            while !Task.isCancelled {
                if !volumeDragging, let current = SystemVolume.current {
                    volume = current
                }
                outputDevices = AudioOutputDevices.outputs()
                currentOutputID = AudioOutputDevices.currentID
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var volumeView: some View {
        Group {
            if let shownVolume = volume {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(get: { shownVolume }, set: { volume = $0 }),
                        in: 0...1
                    ) { editing in
                        volumeDragging = editing
                        if !editing, let level = volume {
                            SystemVolume.set(level)
                        }
                    }
                    .background(popFrameReader("popVolume"))
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var autoSourceTitle: String {
        (coordinator.preferredSource == nil ? "✓ " : "") + "Auto (priority)"
    }

    private func sourceButtonTitle(_ id: SourceID) -> String {
        (coordinator.preferredSource == id ? "✓ " : "") + id.displayName
    }

    private var currentOutput: AudioOutputDevice? {
        outputDevices.first { $0.id == currentOutputID }
    }

    private func outputButtonTitle(_ device: AudioOutputDevice) -> String {
        (currentOutputID == device.id ? "✓ " : "") + device.name
    }

    private func isSourceEnabled(_ id: SourceID) -> Bool {
        switch id {
        case .mediaRemote: return settings.mediaRemoteEnabled
        case .spotify: return settings.spotifyEnabled
        case .appleMusic: return settings.musicEnabled
        case .mpd: return settings.mpdEnabled
        }
    }

    @ViewBuilder
    private var artworkView: some View {
        Group {
            if let artworkImage {
                Image(nsImage: artworkImage)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                    Image(systemName: "music.note")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 160, height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 6, y: 2)
        .onTapGesture { coordinator.openActiveSourceApp() }
        .onHover { hovering in
            if hovering, coordinator.activeSourceBundleID != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(coordinator.activeSourceBundleID != nil ? "Open source app" : "")
        .background(popFrameReader("popArtwork"))
    }

    @ViewBuilder
    private func progressView(track: Track) -> some View {
        let duration = max(track.duration ?? 0, 1)
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { seekValue ?? min(coordinator.state.position, duration) },
                    set: { seekValue = $0 }
                ),
                in: 0...duration
            ) { editing in
                if !editing, let value = seekValue {
                    coordinator.send(.seek(value))
                    seekValue = nil
                }
            }
            .disabled(coordinator.activeSource == nil)
            .background(popFrameReader("popProgress"))
            HStack {
                Text(formatTime(seekValue ?? coordinator.state.position))
                Spacer()
                Text(formatTime(track.duration))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }

    private var transportView: some View {
        HStack(spacing: 28) {
            Button { coordinator.send(.previous) } label: {
                Image(systemName: "backward.fill").font(.system(size: 18))
            }
            .buttonStyle(.plain)
            .help("Previous")
            .background(popFrameReader("popPrev"))
            Button { coordinator.send(.playPause) } label: {
                Image(systemName: coordinator.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30))
            }
            .buttonStyle(.plain)
            .help(coordinator.state.isPlaying ? "Pause" : "Play")
            .background(popFrameReader("popPlay"))
            Button { coordinator.send(.next) } label: {
                Image(systemName: "forward.fill").font(.system(size: 18))
            }
            .buttonStyle(.plain)
            .help("Next")
            .background(popFrameReader("popNext"))
        }
        .disabled(coordinator.activeSource == nil)
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.slash")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("Nothing playing")
                .font(.headline)
            Text("Play something in any app that publishes to Now Playing (Plexamp, IINA, VLC, QuickTime, a browser), in Spotify or Music, or on your MPD server. Enable more sources in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(SourceID.allCases, id: \.self) { sourceID in
                if let message = coordinator.sourceErrors[sourceID] {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 24)
    }
}


private func popFrameReader(_ name: String) -> some View {
    GeometryReader { geo in
        Color.clear.preference(key: ControlFramesKey.self, value: [name: geo.frame(in: .named("popRoot"))])
    }
}
