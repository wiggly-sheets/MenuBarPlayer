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

private struct NativePopUpItem: Equatable {
    let title: String
    let symbol: String?
}

private struct NativePopUpButton: NSViewRepresentable {
    let items: [NativePopUpItem]
    let selectedIndex: Int
    let onSelect: (Int) -> Void

    func makeCoordinator() -> CoordinatorBox { CoordinatorBox(onSelect: onSelect) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.imagePosition = .imageLeading
        button.cell?.wraps = false
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.truncatesLastVisibleLine = true
        button.wantsLayer = true
        button.layer?.masksToBounds = true
        button.target = context.coordinator
        button.action = #selector(CoordinatorBox.select(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect
        let signature = items.map { $0.title + "|" + ($0.symbol ?? "") }.joined(separator: "||")
        if context.coordinator.signature != signature {
            context.coordinator.signature = signature
            button.removeAllItems()
            for item in items {
                let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                if let symbol = item.symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                    image.isTemplate = true
                    image.size = NSSize(width: 14, height: 14)
                    menuItem.image = image
                }
                button.menu?.addItem(menuItem)
            }
        }
        let clamped = min(max(selectedIndex, 0), max(button.numberOfItems - 1, 0))
        if button.indexOfSelectedItem != clamped {
            button.selectItem(at: clamped)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.fittingSize.width, height: proposal.height ?? 22)
    }

    final class CoordinatorBox: NSObject {
        var onSelect: (Int) -> Void
        var signature = ""
        init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
        @objc func select(_ sender: NSPopUpButton) { onSelect(sender.indexOfSelectedItem) }
    }
}

struct PopoverView: View {
    @EnvironmentObject private var coordinator: Coordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var analyzer: SpectrumAnalyzer

    @EnvironmentObject private var dragState: PopoverDragState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var artworkImage: NSImage?
    @State private var seekValue: Double?
    @State private var anchorPos: Double = 0
    @State private var anchorDate: Date = .now
    @State private var volumeResolved = false
    @State private var gearHovered = false
    @State private var powerHovered = false
    @State private var volume: Double?
    @State private var hoveredControl: TransportControl?
    @State private var outputDevices: [AudioOutputDevice] = []
    @State private var currentOutputID: AudioDeviceID?

    @State private var queueItems: [QueueItem] = []
    @State private var queueSource: SourceID?
    @State private var queueRequest = 0
    @State private var queueLoading = false
    @State private var hoveredQueuePosition: Int?
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onToggleMute: (() -> Void)?
    var onMaxVolume: (() -> Void)?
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
                    VisualizerView(style: settings.popoverVisualizerStyle, playing: coordinator.state.isPlaying, barCount: 24, height: 30, tint: settings.popoverTintColor, framesPerSecond: 60)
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

            Color.clear.frame(height: 12)

            HStack(spacing: 6) {
                NativePopUpButton(
                    items: sourceItems,
                    selectedIndex: sourceSelection,
                    onSelect: selectSource
                )
                .frame(width: 104, height: 22)
                .help("Switch audio source")
                if !outputDevices.isEmpty {
                    Divider()
                        .frame(height: 16)
                    NativePopUpButton(
                        items: outputItems,
                        selectedIndex: outputSelection,
                        onSelect: selectOutput
                    )
                    .frame(width: 108, height: 22)
                    .help(currentOutput?.name ?? "Switch output device")
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Button { onOpenSettings?() } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(gearHovered ? Color.primary : Color.secondary)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(gearHovered ? Color.primary.opacity(0.1) : Color.clear))
                            .contentShape(Rectangle())
                            .onHover { gearHovered = $0 }
                    }
                    .buttonStyle(.plain)
                    .help("Settings")
                    .background(popFrameReader("popGear"))
                    Button { onQuit?() } label: {
                        Image(systemName: "power")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(powerHovered ? Color.primary : Color.secondary)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(powerHovered ? Color.primary.opacity(0.1) : Color.clear))
                            .contentShape(Rectangle())
                            .onHover { powerHovered = $0 }
                    }
                    .buttonStyle(.plain)
                    .help("Quit MenuBarPlayer")
                    .background(popFrameReader("popPower"))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 10)
        .onChange(of: settings.popoverQueuePage) { _, open in
            if open { reloadQueue() }
        }
        .onChange(of: coordinator.state.track) { _, _ in
            if settings.popoverQueuePage { reloadQueue() }
        }
        .onChange(of: coordinator.activeSource) { _, _ in
            if settings.popoverQueuePage { reloadQueue() }
        }
        .frame(width: 360)
        .coordinateSpace(name: "popRoot")
        .background(popFrameReader("popRootFrame"))
        .onPreferenceChange(ControlFramesKey.self) { onControlFrames($0) }
        .task(id: coordinator.state.track?.artworkURL) {
            let url = coordinator.state.track?.artworkURL
            artworkImage = nil
            guard let url else { return }
            let image = await ArtworkStore.shared.image(for: url)
            guard !Task.isCancelled, coordinator.state.track?.artworkURL == url else { return }
            artworkImage = image
        }
        .task {
            while !Task.isCancelled {
                if dragState.volume == nil, let current = SystemVolume.current {
                    if let settled = dragState.settledVolume {
                        if abs(current - settled) <= 0.02 {
                            volume = settled
                            dragState.settledVolume = nil
                        } else if Date() > dragState.volumeHoldUntil {
                            dragState.settledVolume = nil
                            volume = current
                        }
                    } else {
                        volume = current
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .task {
            while !Task.isCancelled {
                outputDevices = AudioOutputDevices.outputs()
                currentOutputID = AudioOutputDevices.currentID
                volumeResolved = true
                let track = coordinator.state.track
                let trackKey = track.map { "\($0.title)|\($0.artist)" } ?? ""
                analyzer.notePlayback(trackKey: trackKey, position: coordinator.state.position, duration: track?.duration)
                if settings.seekBarStyle != .flat {
                    let lookup = coordinator.activeSource == .mediaRemote ? track.map(WaveformLookup.init) : nil
                    analyzer.preparePrecompute(trackKey: trackKey, path: track?.localPath, lookup: lookup)
                } else {
                    analyzer.cancelPrecompute()
                }
                if dragState.seekHold != nil, Date() > dragState.seekHoldUntil {
                    dragState.seekHold = nil
                    resetAnchor()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear { resetAnchor(); coordinator.refreshQueueProbe() }
        .onChange(of: coordinator.state.track.map { "\($0.title)|\($0.artist)|\($0.duration ?? -1)" } ?? "") { _, _ in resetAnchor() }
        .onChange(of: coordinator.state.position) { _, newPos in
            resyncAnchor(to: newPos)
            if let hold = dragState.seekHold, abs(newPos - hold) <= 1.5 {
                dragState.seekHold = nil
            }
        }
        .onChange(of: coordinator.state.isPlaying) { _, _ in resetAnchor() }
    }

    private var volumeView: some View {
        Group {
            if let shownVolume = dragState.volume ?? dragState.settledVolume ?? volume {
                HStack(spacing: 8) {
                    Button { onToggleMute?() } label: {
                        Image(systemName: shownVolume <= 0.001 ? "speaker.slash.fill" : "speaker.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(shownVolume <= 0.001 ? "Unmute" : "Mute")
                    .accessibilityLabel(shownVolume <= 0.001 ? "Unmute" : "Mute")
                    .background(popFrameReader("popMute"))
                    liquidVolumeSlider(shownVolume)
                        .background(popFrameReader("popVolume"))
                    Button { onMaxVolume?() } label: {
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Max volume")
                    .accessibilityLabel("Max volume")
                    .background(popFrameReader("popMax"))
                }
            } else if !volumeResolved {
                Color.clear.frame(height: 22)
            }
        }
    }

    private func liquidVolumeSlider(_ shownVolume: Double) -> some View {
        let dragging = dragState.volume != nil
        let clamped = min(max(shownVolume, 0), 1)
        let accent = settings.accentColor
        return GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = geo.size.height
            let thumbWidth: CGFloat = dragging ? 18 : 16
            let thumbHeight: CGFloat = dragging ? 24 : 16
            let travel = max(0, width - thumbWidth)
            let centerX = thumbWidth / 2 + CGFloat(clamped) * travel
            let trackHeight: CGFloat = dragging ? 8 : 6
            let thumbRadius: CGFloat = dragging ? 9 : 8
            let thumbShape = RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
            let fillWidth: CGFloat = clamped <= 0.001 ? 0 : centerX
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: width, height: trackHeight)
                Capsule(style: .continuous)
                    .fill(accent)
                    .frame(width: fillWidth, height: trackHeight)
                thumbShape
                    .fill(Color.white.opacity(0.16))
                    .frame(width: thumbWidth, height: thumbHeight)
                    .glassEffect(.regular, in: thumbShape)
                    .overlay(thumbShape.strokeBorder(Color.white.opacity(dragging ? 0.55 : 0.35), lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(dragging ? 0.32 : 0.16), radius: dragging ? 7 : 2, x: 0, y: dragging ? 4 : 1)
                    .scaleEffect(dragging && !reduceMotion ? 1.08 : 1)
                    .offset(y: dragging && !reduceMotion ? -2 : 0)
                    .position(x: centerX, y: height / 2)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: dragging)
        }
        .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let target: Double
            switch direction {
            case .increment: target = min(1, clamped + 0.05)
            case .decrement: target = max(0, clamped - 0.05)
            @unknown default: return
            }
            setVolumeLevel(target)
        }
    }

    private func setVolumeLevel(_ level: Double) {
        let clamped = min(max(level, 0), 1)
        volume = clamped
        dragState.volume = nil
        dragState.settledVolume = clamped
        dragState.volumeHoldUntil = Date().addingTimeInterval(3)
        SystemVolume.set(clamped)
    }

    private var attachedSources: [SourceID] {
        SourceID.allCases.filter { coordinator.isAttached($0) }
    }

    private var sourceItems: [NativePopUpItem] {
        [NativePopUpItem(title: "Auto (priority)", symbol: "arrow.triangle.2.circlepath")]
            + attachedSources.map { NativePopUpItem(title: $0.displayName, symbol: $0.symbolName) }
    }
    private var outputItems: [NativePopUpItem] {
        outputDevices.map { NativePopUpItem(title: $0.name, symbol: $0.symbol) }
    }

    private var sourceSelection: Int {
        guard let preferred = coordinator.preferredSource,
              let index = attachedSources.firstIndex(of: preferred) else { return 0 }
        return index + 1
    }

    private func selectSource(_ index: Int) {
        guard index >= 0, index <= attachedSources.count else { return }
        if index == 0 {
            settings.preferredSourceRaw = ""
            coordinator.setPreferredSource(nil)
        } else {
            let id = attachedSources[index - 1]
            settings.preferredSourceRaw = id.rawValue
            coordinator.setPreferredSource(id)
        }
    }

    private var outputSelection: Int {
        guard let currentOutputID else { return 0 }
        return outputDevices.firstIndex { $0.id == currentOutputID } ?? 0
    }

    private func selectOutput(_ index: Int) {
        guard outputDevices.indices.contains(index) else { return }
        let device = outputDevices[index]
        currentOutputID = device.id
        AudioOutputDevices.setDefault(device.id)
    }

    private var currentOutput: AudioOutputDevice? {
        outputDevices.first { $0.id == currentOutputID }
    }


    private func isSourceEnabled(_ id: SourceID) -> Bool {
        switch id {
        case .mediaRemote: return settings.mediaRemoteEnabled
        case .spotify: return settings.spotifyEnabled
        case .appleMusic: return settings.musicEnabled
        case .mpd: return settings.mpdEnabled
        case .mpv: return settings.mpvEnabled
        case .vlc: return settings.vlcEnabled
        case .jellyfin: return settings.jellyfinEnabled
        case .plexamp: return settings.plexampEnabled
        case .iina: return settings.iinaEnabled
        case .swinsian: return settings.swinsianEnabled
        case .kodi: return settings.kodiEnabled
        case .jriver: return settings.jriverEnabled
        case .foobar: return settings.foobarEnabled
        case .lyrion: return settings.lyrionEnabled
        case .emby: return settings.embyEnabled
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
        .scaleEffect(coordinator.state.isPlaying ? 1 : 0.92)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.7), value: coordinator.state.isPlaying)
        .onTapGesture {
            if coordinator.activeSourceBundleID != nil { coordinator.openActiveSourceApp() }
        }
        .onHover { hovering in
            if hovering, coordinator.activeSourceBundleID != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(coordinator.activeSourceBundleID != nil ? "Open source app" : "")
        .background(popFrameReader("popArtwork"))
        .accessibilityLabel(coordinator.activeSourceBundleID != nil ? "Open source app" : "")
        .accessibilityAddTraits(coordinator.activeSourceBundleID != nil ? .isButton : [])
        .accessibilityAction {
            if coordinator.activeSourceBundleID != nil { coordinator.openActiveSourceApp() }
        }
        .accessibilityHidden(coordinator.activeSourceBundleID == nil)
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
        let resolvedDuration: Double? = track.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let seekable = coordinator.canSeek && resolvedDuration != nil
        return VStack(spacing: 2) {
            progressBarTimeline(duration: resolvedDuration)
                .allowsHitTesting(seekable)
                .accessibilityHidden(!seekable)
                .background(popFrameReader("popProgress"))
                .tint(settings.accentColor)
            TimelineView(.periodic(from: Date.now, by: 0.25)) { context in
                let predicted = anchorPos + (coordinator.state.isPlaying ? context.date.timeIntervalSince(anchorDate) : 0)
                let shown = displayedPosition(predicted: predicted, duration: resolvedDuration)
                progressTimes(duration: resolvedDuration, shown: shown)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .background(popFrameReader("popTime"))
            }
        }
    }

    private func progressBarTimeline(duration: Double?) -> some View {
        VisualizerTickView(active: coordinator.state.isPlaying, framesPerSecond: 60) { date in
            let predicted = anchorPos + (coordinator.state.isPlaying ? date.timeIntervalSince(anchorDate) : 0)
            progressBar(duration: duration, shown: displayedPosition(predicted: predicted, duration: duration))
        }
    }

    private func displayedPosition(predicted: Double, duration: Double?) -> Double {
        if let duration {
            return seekValue ?? dragState.seek ?? dragState.seekHold ?? min(max(predicted, 0), duration)
        }
        return max(0, predicted)
    }

    @ViewBuilder
    private func progressBar(duration: Double?, shown: Double) -> some View {
        if let duration {
            if settings.seekBarStyle == .flat {
                Slider(
                    value: Binding(
                        get: { shown },
                        set: { if coordinator.canSeek { seekValue = $0 } }
                    ),
                    in: 0...duration
                ) { editing in
                    if editing {
                        dragState.seekHold = nil
                        dragState.seek = nil
                        seekValue = shown
                    } else if coordinator.canSeek, let value = seekValue {
                        coordinator.send(.seek(value))
                        dragState.seekHold = value
                        dragState.seekHoldUntil = Date().addingTimeInterval(4)
                        seekValue = nil
                    }
                }
            } else {
                waveformSeekBar(duration: duration, shown: shown)
            }
        } else {
            Capsule()
                .fill(Color.secondary.opacity(0.25))
                .frame(height: 4)
                .frame(maxHeight: 22)
                .accessibilityHidden(true)
        }
    }

    private func progressTimes(duration: Double?, shown: Double) -> some View {
        HStack {
            Text(formatTime(shown))
            Spacer()
            if let duration {
                Text(settings.timeDisplayMode == .remaining || (settings.timeDisplayMode == .toggle && settings.timeDisplayFlipped) ? "-" + formatTime(max(0, duration - shown)) : formatTime(duration))
            } else {
                Text("Live")
            }
        }
    }

    /// Smooth-envelope or blocky seek bar. Draws peaks recorded during this
    /// session's playback (see WaveformBuckets); unplayed sections stay
    /// flat. Dragging seeks, same as the flat slider.
    private func waveformSeekBar(duration: Double, shown: Double) -> some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let trackKey = coordinator.state.track.map { "\($0.title)|\($0.artist)" } ?? ""
            let resolvedPeaks = analyzer.displayPeaks(trackKey: trackKey)
            let peaks = resolvedPeaks.isEmpty ? Array(repeating: Float(0), count: WaveformBuckets.count) : resolvedPeaks
            let peakMax = peaks.max() ?? 0
            let gain: Float = peakMax > 0.001 ? min(4, 1 / max(peakMax, 0.25)) : 1
            let displayPeaks = peaks.map { sqrt(min(1, $0 * gain)) }
            Canvas { ctx, size in
                let fraction = CGFloat(min(1, max(0, shown / max(duration, 0.01))))
                if settings.seekBarStyle == .blocks {
                    let n = max(1, peaks.count)
                    let slot = size.width / CGFloat(n)
                    let midY = size.height / 2
                    ctx.fill(Path(CGRect(x: 0, y: midY - 0.5, width: size.width, height: 1)), with: .color(Color.secondary.opacity(0.5)))
                    for i in 0..<n {
                        let h = max(1, CGFloat(displayPeaks[i]) * (size.height - 2))
                        let rect = CGRect(x: CGFloat(i) * slot + slot * 0.14, y: (size.height - h) / 2, width: max(1, slot * 0.72), height: h)
                        let played = (CGFloat(i) + 0.5) / CGFloat(n) <= fraction
                        ctx.fill(Path(rect), with: .color(played ? settings.accentColor : Color.secondary.opacity(0.35)))
                    }
                } else {
                    let n = max(2, peaks.count)
                    func smoothed(_ i: Int) -> CGFloat {
                        let a = CGFloat(displayPeaks[max(0, i - 1)])
                        let b = CGFloat(displayPeaks[min(displayPeaks.count - 1, i)])
                        let d = CGFloat(displayPeaks[min(displayPeaks.count - 1, i + 1)])
                        return (a + b + d) / 3
                    }
                    let midY = size.height / 2
                    let half = size.height / 2 - 1
                    var upper: [CGPoint] = []
                    upper.reserveCapacity(n)
                    for i in 0..<n {
                        let x = CGFloat(i) / CGFloat(n - 1) * size.width
                        let h = max(0.75, smoothed(i) * half)
                        upper.append(CGPoint(x: x, y: midY - h))
                    }
                    let shape = Path { path in
                        path.move(to: upper[0])
                        for i in 1..<upper.count {
                            let mid = CGPoint(x: (upper[i - 1].x + upper[i].x) / 2, y: (upper[i - 1].y + upper[i].y) / 2)
                            path.addQuadCurve(to: mid, control: upper[i - 1])
                        }
                        path.addLine(to: upper[upper.count - 1])
                        for i in stride(from: upper.count - 1, through: 0, by: -1) {
                            path.addLine(to: CGPoint(x: upper[i].x, y: size.height - upper[i].y))
                        }
                        path.closeSubpath()
                    }
                    ctx.fill(shape, with: .color(Color.secondary.opacity(0.35)))
                    ctx.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * fraction, height: size.height)))
                    ctx.fill(shape, with: .color(settings.accentColor))
                }
                let x = size.width * fraction
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(Color.primary.opacity(0.7)))
            }
            .frame(width: width, height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard coordinator.canSeek else { return }
                        let f = min(1, max(0, value.location.x / width))
                        seekValue = Double(f) * duration
                    }
                    .onEnded { _ in
                        if coordinator.canSeek, let value = seekValue {
                            coordinator.send(.seek(value))
                            dragState.seekHold = value
                            dragState.seekHoldUntil = Date().addingTimeInterval(4)
                            seekValue = nil
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Seek")
            .accessibilityValue(Text(formatTime(shown)))
            .accessibilityAdjustableAction { direction in
                guard coordinator.canSeek, duration > 0 else { return }
                let base = seekValue ?? dragState.seek ?? dragState.seekHold ?? shown
                let target: Double
                switch direction {
                case .increment: target = min(duration, base + 10)
                case .decrement: target = max(0, base - 10)
                @unknown default: return
                }
                seekValue = nil
                dragState.seek = nil
                dragState.seekHold = target
                dragState.seekHoldUntil = Date().addingTimeInterval(4)
                coordinator.send(.seek(target))
            }
        }
        .frame(height: 22)
    }

    private var visibleControls: [TransportControl] {
        settings.popoverControls.filter { !settings.hiddenPopoverControls.contains($0) }
    }

    private var transportView: some View {
        let controls = visibleControls
        let count = controls.count
        // Scale sizes and spacing down as more controls are shown so the
        // whole row fits the 312pt between the popover's 24pt margins;
        // the default three-control look is unchanged.
        let playSize: CGFloat = count <= 5 ? 40 : 32
        let otherFrame: CGFloat = count <= 5 ? 28 : 24
        let glyph: CGFloat = count <= 5 ? 22 : 18
        let smallGlyph: CGFloat = count <= 5 ? 20 : 17
        let framesTotal = controls.reduce(CGFloat(0)) { $0 + ($1 == .playPause ? playSize : otherFrame) }
        let spacing: CGFloat = count > 1 ? min(28, max(8, (312 - framesTotal) / CGFloat(count - 1))) : 28
        return HStack(spacing: spacing) {
            ForEach(controls, id: \.self) { control in
                controlButton(control, playSize: playSize, otherFrame: otherFrame, glyph: glyph, smallGlyph: smallGlyph)
            }
        }
        .disabled(coordinator.activeSource == nil)
        .padding(.vertical, 12)
    }

    private func triggerControl(_ control: TransportControl, action: () -> Void) {
        dragState.flashPressed(control)
        action()
    }

    private func styledControlLabel<Content: View>(
        _ control: TransportControl,
        frame: CGFloat,
        active: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let enabled = coordinator.canUse(control)
        let hovered = enabled && hoveredControl == control
        let pressed = enabled && dragState.pressedControl == control
        let fill: Color = active ? settings.accentColor.opacity(0.16) : Color.clear
        let scale: CGFloat = reduceMotion ? 1 : (pressed ? 0.86 : (hovered ? 1.08 : 1))
        let yOffset: CGFloat = reduceMotion ? 0 : (pressed ? 0.5 : 0)
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(fill)
            content()
                .scaleEffect(scale)
                .offset(y: yOffset)
                .opacity(pressed ? 0.72 : 1)
        }
        .frame(width: frame, height: frame)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.62), value: pressed)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.68), value: hovered)
        .onHover { inside in
            guard enabled else {
                if hoveredControl == control { hoveredControl = nil }
                return
            }
            if inside {
                hoveredControl = control
            } else if hoveredControl == control {
                hoveredControl = nil
            }
        }
    }

    @ViewBuilder
    private func controlButton(_ control: TransportControl, playSize: CGFloat, otherFrame: CGFloat, glyph: CGFloat, smallGlyph: CGFloat) -> some View {
        switch control {
        case .previous:
            Button { triggerControl(.previous) { coordinator.send(.previous) } } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "backward.fill").font(.system(size: glyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Previous")
            .accessibilityLabel("Previous track")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .playPause:
            Button { triggerControl(.playPause) { coordinator.send(.playPause) } } label: {
                styledControlLabel(control, frame: playSize) {
                    Image(systemName: coordinator.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: playSize))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help(coordinator.state.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(coordinator.state.isPlaying ? "Pause" : "Play")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .next:
            Button { triggerControl(.next) { coordinator.send(.next) } } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "forward.fill").font(.system(size: glyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Next")
            .accessibilityLabel("Next track")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .stop:
            Button { triggerControl(.stop) { coordinator.send(.stop) } } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "stop.fill").font(.system(size: glyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Stop")
            .accessibilityLabel("Stop")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .skipBack:
            Button { triggerControl(.skipBack) { coordinator.send(.seekRelative(-10)) } } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "gobackward.10").font(.system(size: glyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Skip back 10 seconds")
            .accessibilityLabel("Skip back 10 seconds")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .skipForward:
            Button { triggerControl(.skipForward) { coordinator.send(.seekRelative(10)) } } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "goforward.10").font(.system(size: glyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Skip forward 10 seconds")
            .accessibilityLabel("Skip forward 10 seconds")
            .background(popFrameReader("ctl-" + control.rawValue))
        case .shuffle:
            Button { triggerControl(.shuffle) { if let on = coordinator.state.shuffle { coordinator.send(.setShuffle(!on)) } } } label: {
                styledControlLabel(control, frame: otherFrame, active: coordinator.state.shuffle == true) {
                    Image(systemName: "shuffle").font(.system(size: smallGlyph))
                        .foregroundStyle(coordinator.state.shuffle == true ? settings.accentColor : Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help(coordinator.state.shuffle.map { $0 ? "Shuffle on" : "Shuffle off" } ?? "Shuffle not available")
            .accessibilityLabel("Shuffle")
            .accessibilityValue(coordinator.state.shuffle.map { $0 ? "On" : "Off" } ?? "Not available")
            .accessibilityAddTraits(coordinator.state.shuffle == true ? .isSelected : [])
            .background(popFrameReader("ctl-" + control.rawValue))
        case .toggleRepeat:
            Button {
                triggerControl(.toggleRepeat) {
                    let cur = coordinator.state.repeatMode ?? .off
                    coordinator.send(.setRepeat(AppleScriptSource.nextRepeatMode(cur, id: coordinator.activeSource)))
                }
            } label: {
                styledControlLabel(control, frame: otherFrame, active: coordinator.state.repeatMode != nil && coordinator.state.repeatMode != .off) {
                    Image(systemName: coordinator.state.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: smallGlyph))
                        .foregroundStyle(coordinator.state.repeatMode != nil && coordinator.state.repeatMode != .off ? settings.accentColor : Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help(coordinator.state.repeatMode.map { $0 == .one ? "Repeat one" : $0 == .all ? "Repeat all" : "Repeat off" } ?? "Repeat not available")
            .accessibilityLabel("Repeat")
            .accessibilityValue(coordinator.state.repeatMode.map { $0 == .one ? "One" : $0 == .all ? "All" : "Off" } ?? "Not available")
            .accessibilityAddTraits(coordinator.state.repeatMode != nil && coordinator.state.repeatMode != .off ? .isSelected : [])
            .background(popFrameReader("ctl-" + control.rawValue))
        case .queue:
            Button {
                triggerControl(.queue) {
                    if coordinator.activeQueueAvailable { settings.popoverQueuePage = true }
                }
            } label: {
                styledControlLabel(control, frame: otherFrame) {
                    Image(systemName: "list.bullet").font(.system(size: smallGlyph))
                }
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canUse(control))
            .help("Show up next tracks")
            .accessibilityLabel("Up next")
            .background(popFrameReader("ctl-" + control.rawValue))
        }
    }

    private func reloadQueue() {
        queueRequest += 1
        let request = queueRequest
        let source = coordinator.activeSource
        queueSource = source
        queueItems = []
        queueLoading = true
        coordinator.refreshQueueProbe()
        coordinator.queueItems { items in
            guard queueRequest == request, queueSource == source, coordinator.activeSource == source else { return }
            queueItems = items
            queueLoading = false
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
            if !coordinator.activeQueueAvailable {
                Text("Up next is not available for this source.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if queueSource != coordinator.activeSource || queueLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading queue…").foregroundStyle(.secondary)
                }
            } else if queueItems.isEmpty {
                Text("Queue is empty.")
                    .foregroundStyle(.secondary)
            } else {
                let request = queueRequest
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(queueItems) { item in
                            let jumpable = !item.isCurrent && coordinator.activeQueueJumpAvailable
                            let row = HStack(spacing: 8) {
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
                                Spacer(minLength: 4)
                                if item.isCurrent && (coordinator.state.shuffle == true || (coordinator.state.repeatMode != nil && coordinator.state.repeatMode != .off)) {
                                    HStack(spacing: 8) {
                                        if coordinator.state.shuffle == true {
                                            Image(systemName: "shuffle")
                                                .accessibilityLabel("Shuffle on")
                                        }
                                        if coordinator.state.repeatMode == .one {
                                            Image(systemName: "repeat.1")
                                                .accessibilityLabel("Repeat one")
                                        } else if coordinator.state.repeatMode == .all {
                                            Image(systemName: "repeat")
                                                .accessibilityLabel("Repeat all")
                                        }
                                    }
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                }
                                if jumpable {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(hoveredQueuePosition == item.position ? Color.primary : Color.secondary.opacity(0.6))
                                }
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(jumpable && hoveredQueuePosition == item.position ? Color.primary.opacity(0.08) : Color.clear))
                            .onHover { hovering in
                                if hovering {
                                    hoveredQueuePosition = item.position
                                } else if hoveredQueuePosition == item.position {
                                    hoveredQueuePosition = nil
                                }
                            }
                            let state = item.isCurrent ? ["Now playing", coordinator.state.shuffle == true ? "Shuffle on" : nil, coordinator.state.repeatMode == .one ? "Repeat one" : coordinator.state.repeatMode == .all ? "Repeat all" : nil].compactMap { $0 } : []
                            let accessible = ([item.title, item.artist] + state).filter { !$0.isEmpty }.joined(separator: ", ") + (jumpable ? ", Play now" : "")
                            Group {
                                if jumpable {
                                    Button {
                                        guard queueRequest == request, queueSource == coordinator.activeSource else { return }
                                        coordinator.send(.playAtPosition(item.position))
                                        settings.popoverQueuePage = false
                                    } label: { row }
                                    .buttonStyle(.plain)
                                } else {
                                    row
                                }
                            }
                            .background {
                                if jumpable {
                                    popFrameReader("queue-\(item.position)")
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(accessible)
                        }
                    }
                }
                .frame(maxHeight: 320)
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
                    .background(popFrameReader("popSettings"))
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
