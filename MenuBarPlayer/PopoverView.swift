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

    @EnvironmentObject private var dragState: PopoverDragState

    @State private var artworkImage: NSImage?
    @State private var seekValue: Double?
    @State private var anchorPos: Double = 0
    @State private var anchorDate: Date = .now
    @State private var volumeResolved = false
    @State private var gearHovered = false
    @State private var powerHovered = false
    @State private var volume: Double?
    @State private var volumeDragging = false
    @State private var outputDevices: [AudioOutputDevice] = []
    @State private var currentOutputID: AudioDeviceID?

    @State private var queueItems: [QueueItem] = []
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onToggleMute: (() -> Void)?
    var onControlFrames: ([String: CGRect]) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            if settings.popoverQueuePage {
                queuePage
            } else if let track = coordinator.state.track {
                artworkView
                VStack(spacing: 1) {
                    if settings.popoverMarquee {
                        MarqueeText(text: track.title, width: 312, scrolling: true, font: .title2.weight(.semibold), textAlignment: .center)
                    } else {
                        Text(track.title)
                            .font(.title2.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .multilineTextAlignment(.center)
                    }
                    if !track.album.isEmpty {
                        Text(track.album)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 14)

                if settings.popoverVisualizer {
                    VisualizerView(style: settings.popoverVisualizerStyle, bands: analyzer.isRunning ? analyzer.bands : [], playing: coordinator.state.isPlaying, barCount: 24, height: 30, tint: settings.popoverTintColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }

                progressView(track: track)
                    .padding(.top, 4)
                volumeView
                    .padding(.top, 6)
                transportView
            } else {
                emptyView
            }

            Divider()
                .padding(.top, 14)
                .padding(.bottom, 2)

            HStack(spacing: 8) {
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
                    HStack(spacing: 4) {
                        Image(systemName: (coordinator.preferredSource ?? coordinator.activeSource ?? .mediaRemote).symbolName)
                        Text(coordinator.preferredSource?.displayName ?? coordinator.activeSource?.displayName ?? "Auto")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                }
                .menuStyle(.borderlessButton)
                .help("Switch audio source")
                .background(popFrameReader("popSource"))
                if !outputDevices.isEmpty {
                    Divider()
                        .frame(height: 16)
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
                                .font(.system(size: 11))
                            Text(currentOutput?.name ?? "Output")
                                .lineLimit(1)
                                .frame(maxWidth: 120, alignment: .leading)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    }
                    .menuStyle(.borderlessButton)
                    .help(currentOutput?.name ?? "Switch output device")
                    .background(popFrameReader("popOutput"))
                }
                Spacer()
                Button { onOpenSettings?() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 13))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(gearHovered ? 0.1 : 0)))
                        .onHover { gearHovered = $0 }
                }
                .buttonStyle(.plain)
                .help("Settings")
                .background(popFrameReader("popGear"))
                Button { onQuit?() } label: {
                    Image(systemName: "power").font(.system(size: 13))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(powerHovered ? 0.1 : 0)))
                        .onHover { powerHovered = $0 }
                }
                .buttonStyle(.plain)
                .help("Quit MenuBarPlayer")
                .background(popFrameReader("popPower"))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 10)
        .onChange(of: settings.popoverQueuePage) { _, open in
            if open { coordinator.queueItems { queueItems = $0 } }
        }
        .frame(width: 360)
        .coordinateSpace(name: "popRoot")
        .background(popFrameReader("popRootFrame"))
        .onPreferenceChange(ControlFramesKey.self) { onControlFrames($0) }
        .task(id: coordinator.state.track?.artworkURL) {
            let image = await ArtworkStore.shared.image(for: coordinator.state.track?.artworkURL)
            guard !Task.isCancelled else { return }
            artworkImage = image
        }
        .task {
            while !Task.isCancelled {
                if dragState.volume == nil && !volumeDragging, let current = SystemVolume.current {
                    volume = current
                }
                outputDevices = AudioOutputDevices.outputs()
                currentOutputID = AudioOutputDevices.currentID
                volumeResolved = true
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear { resetAnchor() }
        .onChange(of: coordinator.state.track.map { "\($0.title)|\($0.artist)|\($0.duration ?? -1)" } ?? "") { _, _ in resetAnchor() }
        .onChange(of: coordinator.state.position) { _, newPos in resyncAnchor(to: newPos) }
        .onChange(of: coordinator.state.isPlaying) { _, _ in resetAnchor() }
    }

    private var volumeView: some View {
        Group {
            if let shownVolume = dragState.volume ?? volume {
                HStack(spacing: 8) {
                    Button { onToggleMute?() } label: {
                        Image(systemName: shownVolume <= 0.001 ? "speaker.slash.fill" : "speaker.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(shownVolume <= 0.001 ? "Unmute" : "Mute")
                    .accessibilityLabel(shownVolume <= 0.001 ? "Unmute" : "Mute")
                    .background(popFrameReader("popMute"))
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
            .tint(settings.accentColor)
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else if !volumeResolved {
                Color.clear.frame(height: 22)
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
                    RoundedRectangle(cornerRadius: 18).fill(.quaternary)
                    Image(systemName: "music.note")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 200, height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(radius: 10, y: 4)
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
        .accessibilityLabel("Open source app")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { coordinator.openActiveSourceApp() }
    }

    private func resetAnchor() {
        anchorPos = coordinator.state.position
        anchorDate = Date()
    }

    private func resyncAnchor(to newPos: Double) {
        let predicted = anchorPos + (coordinator.state.isPlaying ? Date().timeIntervalSince(anchorDate) : 0)
        if abs(newPos - predicted) > 1.5 || !coordinator.state.isPlaying {
            anchorPos = newPos
            anchorDate = Date()
        }
    }

    private func progressView(track: Track) -> some View {
        let duration = max(track.duration ?? 0, 1)
        return TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let predicted = anchorPos + (coordinator.state.isPlaying ? context.date.timeIntervalSince(anchorDate) : 0)
            let shown = dragState.seek ?? seekValue ?? min(max(predicted, 0), duration)
            VStack(spacing: 2) {
                Slider(
                    value: Binding(
                        get: { shown },
                        set: { seekValue = $0 }
                    ),
                    in: 0...duration
                ) { editing in
                    if !editing, let value = seekValue {
                        coordinator.send(.seek(value))
                        seekValue = nil
                        anchorPos = value
                        anchorDate = Date()
                    }
                }
                .disabled(coordinator.activeSource == nil)
                .background(popFrameReader("popProgress"))
            .tint(settings.accentColor)
                HStack {
                    Text(formatTime(shown))
                    Spacer()
                    Text(settings.timeDisplayMode == .remaining || (settings.timeDisplayMode == .toggle && settings.timeDisplayFlipped) ? "-" + formatTime(max(0, (track.duration ?? 0) - shown)) : formatTime(track.duration))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .background(popFrameReader("popTime"))
            }
        }
    }

    private var visibleControls: [TransportControl] {
        settings.popoverControls.filter { !settings.hiddenPopoverControls.contains($0) }
    }

    private var transportView: some View {
        HStack(spacing: 28) {
            ForEach(visibleControls, id: \.self) { control in
                controlButton(control)
            }
        }
        .disabled(coordinator.activeSource == nil)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func controlButton(_ control: TransportControl) -> some View {
        switch control {
        case .previous:
            Button { coordinator.send(.previous) } label: {
                Image(systemName: "backward.fill").font(.system(size: 22))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Previous")
            .accessibilityLabel("Previous track")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .playPause:
            Button { coordinator.send(.playPause) } label: {
                Image(systemName: coordinator.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 40))
            }
            .buttonStyle(.plain)
            .help(coordinator.state.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(coordinator.state.isPlaying ? "Pause" : "Play")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .next:
            Button { coordinator.send(.next) } label: {
                Image(systemName: "forward.fill").font(.system(size: 22))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Next")
            .accessibilityLabel("Next track")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .skipBack:
            Button { coordinator.send(.seekRelative(-10)) } label: {
                Image(systemName: "gobackward.10").font(.system(size: 22))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Skip back 10 seconds")
            .accessibilityLabel("Skip back 10 seconds")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .skipForward:
            Button { coordinator.send(.seekRelative(10)) } label: {
                Image(systemName: "goforward.10").font(.system(size: 22))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Skip forward 10 seconds")
            .accessibilityLabel("Skip forward 10 seconds")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .shuffle:
            Button { if let on = coordinator.state.shuffle { coordinator.send(.setShuffle(!on)) } } label: {
                Image(systemName: "shuffle").font(.system(size: 20))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(coordinator.state.shuffle == true ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(coordinator.state.shuffle == nil)
            .help("Shuffle")
            .accessibilityLabel("Shuffle")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .toggleRepeat:
            Button {
                let cur = coordinator.state.repeatMode ?? .off
                coordinator.send(.setRepeat(cur == .off ? .all : cur == .all ? .one : .off))
            } label: {
                Image(systemName: coordinator.state.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 20))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(coordinator.state.repeatMode != nil && coordinator.state.repeatMode != .off ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(coordinator.state.repeatMode == nil)
            .help(coordinator.state.repeatMode == .one ? "Repeat one" : coordinator.state.repeatMode == .all ? "Repeat all" : "Repeat off")
            .accessibilityLabel("Repeat")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .queue:
            Button { } label: {
                Image(systemName: "list.bullet").font(.system(size: 20))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.activeQueueAvailable)
            .help("Show up next tracks")
            .accessibilityLabel("Up next")
            .background(popFrameReader("ctl-" + control.rawValue))
        }
    }

    private var queuePage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    settings.popoverQueuePage = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                }
                .buttonStyle(.plain)
                .background(popFrameReader("popQueueBack"))
                Spacer()
                Text("Up Next").font(.headline)
                Spacer()
                Color.clear.frame(width: 44, height: 1)
            }
            if !coordinator.hasMPDSource && coordinator.activeSource != .mediaRemote {
                Text("Up next is not available for this source.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if queueItems.isEmpty {
                Text("Queue is empty.")
                    .foregroundStyle(.secondary)
            } else {
                if coordinator.state.shuffle == true {
                    Text("Shuffle on: play order differs from playlist order.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if coordinator.state.repeatMode == .one {
                    Text("Repeat one: current track repeats.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(queueItems) { item in
                    HStack(spacing: 8) {
                        if item.isCurrent {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(.secondary)
                        } else {
                            Color.clear.frame(width: 16, height: 1)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).lineLimit(1)
                            if !item.artist.isEmpty {
                                Text(item.artist)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .background {
                        if !item.isCurrent {
                            popFrameReader("queue-\(item.position)")
                        }
                    }
                    .accessibilityLabel(item.title)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(.quaternary).frame(width: 72, height: 72)
                Image(systemName: "music.note.slash")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
            }
            Text("Nothing playing")
                .font(.headline)
            Text("Play something in any app that publishes to Now Playing (Plexamp, IINA, VLC, QuickTime, a browser), in Spotify or Music, or on your MPD server. Enable more sources in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if onOpenSettings != nil {
                Button("Open Settings") { onOpenSettings?() }
            }
            ForEach(SourceID.allCases, id: \.self) { sourceID in
                if let message = coordinator.sourceErrors[sourceID] {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 32)
    }
}


private func popFrameReader(_ name: String) -> some View {
    GeometryReader { geo in
        Color.clear.preference(key: ControlFramesKey.self, value: [name: geo.frame(in: .named("popRoot"))])
    }
}
