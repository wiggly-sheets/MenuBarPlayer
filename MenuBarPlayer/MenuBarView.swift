import AppKit
import SwiftUI

/// The little bars that bounce while music plays, like the waveform badge on
/// notch players. driven by the live spectrum when the tap is running,
/// otherwise by a gentle synthesized motion.
struct WaveBars: View {
    var playing: Bool
    var barCount: Int = 5
    var height: CGFloat = 14
    var color: Color = .primary

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            HStack(spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: barHeight(index, date: context.date))
                }
            }
            .frame(height: height)
        }
    }

    private func barHeight(_ index: Int, date: Date) -> CGFloat {
        let minimum = height * 0.18
        guard playing else { return minimum }
        let phase = date.timeIntervalSinceReferenceDate
        let wave = abs(sin(phase * 2.6 + Double(index) * 1.25)) * 0.65
            + abs(sin(phase * 5.1 + Double(index) * 0.7)) * 0.35
        return max(2, minimum + (height - minimum) * min(1, wave))
    }
}

/// Bars driven by the live spectrum bands.
struct SpectrumBars: View {
    var bands: [Float]
    var barCount: Int = 5
    var height: CGFloat = 14
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 2.5, height: barHeight(index))
            }
        }
        .frame(height: height)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        guard !bands.isEmpty, barCount > 1 else { return 2 }
        let position = Double(index) * Double(bands.count - 1) / Double(barCount - 1)
        let lower = bands[Int(position.rounded(.down))]
        let upper = bands[min(bands.count - 1, Int(position.rounded(.up)))]
        let value = position.truncatingRemainder(dividingBy: 1) == 0 ? lower : (lower + upper) / 2
        return max(2, height * CGFloat(min(1, max(0.08, value))))
    }
}

/// One line of track text, optionally scrolling when it overflows its slot.
struct MarqueeText: View {
    var text: String
    var width: CGFloat = 170
    var scrolling: Bool = false

    @State private var measuredWidth: CGFloat = 0
    @State private var animate = false

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { measuredWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { _, newValue in measuredWidth = newValue }
                    }
                )
                .opacity(0)

            if scrolling && measuredWidth > width {
                HStack(spacing: 40) {
                    Text(text).fixedSize(horizontal: true, vertical: false).lineLimit(1)
                    Text(text).fixedSize(horizontal: true, vertical: false).lineLimit(1)
                }
                .offset(x: animate ? -(measuredWidth + 40) : 0)
                .animation(
                    .linear(duration: Double(max(measuredWidth, 1)) / 40).repeatForever(autoreverses: false),
                    value: animate
                )
            } else {
                Text(text).lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(width: width, alignment: .leading)
        .clipped()
        .task(id: text) {
            animate = false
            try? await Task.sleep(for: .milliseconds(700))
            animate = true
        }
        .onChange(of: text) {
            animate = false
        }
    }
}

/// The status item itself: artwork, scrolling title, visualizer and transport
/// buttons, each independently switchable in Settings.
struct MenuBarView: View {
    @EnvironmentObject private var coordinator: Coordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var analyzer: SpectrumAnalyzer

    var onControlFrames: ([String: CGRect]) -> Void = { _ in }

    @State private var artworkImage: NSImage?

    var body: some View {
        HStack(spacing: 6) {
            if settings.showArtwork {
                artworkView
            }
            if settings.showTitle, let track = coordinator.state.track {
                MarqueeText(
                    text: track.menuBarText(settings.titleDetail),
                    width: 170,
                    scrolling: settings.marquee
                )
            }
            if settings.showVisualizer {
                if analyzer.isRunning {
                    SpectrumBars(bands: analyzer.bands, barCount: 5, height: 14)
                } else {
                    WaveBars(playing: coordinator.state.isPlaying, barCount: 5, height: 14)
                }
            }
            if settings.showControls {
                controlsView
            }
            if !showsAnything {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .task(id: coordinator.state.track?.artworkURL) {
            let image = await ArtworkStore.shared.smallImage(for: coordinator.state.track?.artworkURL)
            guard !Task.isCancelled else { return }
            artworkImage = image
        }
        .coordinateSpace(name: "statusRoot")
        .onPreferenceChange(ControlFramesKey.self) { onControlFrames($0) }
    }

    private var showsAnything: Bool {
        if settings.showArtwork { return true }
        if settings.showTitle && coordinator.state.track != nil { return true }
        if settings.showVisualizer { return true }
        if settings.showControls { return true }
        return false
    }

    private var artworkView: some View {
        Group {
        if let artworkImage {
            Image(nsImage: artworkImage)
                .interpolation(.high)
                .resizable()
                .scaledToFill()
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if coordinator.state.track != nil {
            Image(systemName: "music.note")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
        }
        }
    }

    private var controlsView: some View {
        HStack(spacing: 3) {
            Button { coordinator.send(.previous) } label: {
                Image(systemName: "backward.fill").font(.system(size: 9))
                    .background(frameReader("prev"))
            }
            .buttonStyle(.plain)
            .disabled(coordinator.activeSource == nil)
            .help("Previous")
            Button { coordinator.send(.playPause) } label: {
                Image(systemName: coordinator.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10))
                    .background(frameReader("play"))
            }
            .buttonStyle(.plain)
            .disabled(coordinator.activeSource == nil)
            .help(coordinator.state.isPlaying ? "Pause" : "Play")
            Button { coordinator.send(.next) } label: {
                Image(systemName: "forward.fill").font(.system(size: 9))
                    .background(frameReader("next"))
            }
            .buttonStyle(.plain)
            .disabled(coordinator.activeSource == nil)
            .help("Next")
        }
    }
}


/// Frames of the transport buttons in the "statusRoot" coordinate space,
/// reported so AppKit hit-testing can dispatch clicks (SwiftUI buttons inside
/// a status item hosting view do not reliably receive clicks).
private struct ControlFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private func frameReader(_ name: String) -> some View {
    GeometryReader { geo in
        Color.clear.preference(key: ControlFramesKey.self, value: [name: geo.frame(in: .named("statusRoot"))])
    }
}
