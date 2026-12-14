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
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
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


/// One visualizer, four styles. Live spectrum bands when the tap runs,
/// synthesized motion otherwise.
struct VisualizerView: View {
    var style: VisualizerStyle
    var bands: [Float]
    var playing: Bool
    var barCount: Int = 5
    var height: CGFloat = 14
    var tint: Color = .primary

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var peaks: [CGFloat] = []
    @State private var peakDates: [Date] = []

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { context in
            switch style {
            case .spectrum:
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<barCount, id: \.self) { index in
                        Capsule().fill(tint)
                            .frame(width: 2.5, height: barHeight(level(index, date: context.date)))
                    }
                }
                // Pin the row to the frame floor: without an explicit height
                // the HStack sizes to the tallest bar and centers, so the
                // bottoms drift up and down with the loudest band.
                .frame(height: height, alignment: .bottom)
            case .mirror:
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<barCount, id: \.self) { index in
                        Capsule().fill(tint)
                            .frame(width: 2.5, height: barHeight(level(index, date: context.date)))
                    }
                }
                .frame(height: height, alignment: .center)
            case .retro:
                retroRow(context.date)
            case .wave:
                wavePath(context.date)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .onChange(of: bands) { _, newBands in updatePeaks(newBands) }
    }

    private func updatePeaks(_ newBands: [Float]) {
        guard !newBands.isEmpty, barCount > 0 else { return }
        if peaks.count != barCount {
            peaks = Array(repeating: 0, count: barCount)
            peakDates = Array(repeating: .distantPast, count: barCount)
        }
        let now = Date()
        for index in 0..<barCount {
            let value = level(index, date: now)
            if value >= peaks[index] {
                peaks[index] = value
                peakDates[index] = now
            }
        }
    }

    private func retroLevel(_ index: Int, date: Date) -> CGFloat {
        let base = level(index, date: date)
        guard peaks.count == barCount, peakDates.count == barCount else { return base }
        let elapsed = date.timeIntervalSince(peakDates[index])
        let held = peaks[index] * max(0, 1 - max(0, elapsed - 0.08) * 1.4)
        // Gamma lift so stacks reach higher segments instead of sitting
        // on the bottom row as a dotted horizontal line.
        return pow(min(1, max(base, held)), 0.7)
    }

    /// Solid floor under every bar: the base 30% never moves, only the
    /// part above it dances, so bars never collapse to nothing.
    private func barHeight(_ level: CGFloat) -> CGFloat {
        let base = height * 0.3
        return max(2, base + (height - base) * level)
    }

    private func level(_ index: Int, date: Date) -> CGFloat {
        if !bands.isEmpty, barCount > 1 {
            let position = Double(index) * Double(bands.count - 1) / Double(barCount - 1)
            let lower = bands[Int(position.rounded(.down))]
            let upper = bands[min(bands.count - 1, Int(position.rounded(.up)))]
            let value = position.truncatingRemainder(dividingBy: 1) == 0 ? lower : (lower + upper) / 2
            return min(1, max(0.08, CGFloat(value)))
        }
        guard playing else { return 0.18 }
        let phase = date.timeIntervalSinceReferenceDate
        let wave = abs(sin(phase * 2.6 + Double(index) * 1.25)) * 0.65
            + abs(sin(phase * 5.1 + Double(index) * 0.7)) * 0.35
        return CGFloat(max(0.18, min(1, 0.18 + 0.82 * wave)))
    }

    private func retroRow(_ date: Date) -> some View {
        // Bottom-up LED stack per band: segments light from the floor as
        // the level rises, with a short peak hold so the top lit segment
        // visibly bumps and falls instead of jittering sideways.
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                let lit = min(4, max(0, Int((retroLevel(index, date: date) * 4).rounded())))
                VStack(spacing: 1) {
                    ForEach([3, 2, 1, 0], id: \.self) { segment in
                        RoundedRectangle(cornerRadius: 0.75)
                            .fill(segmentColor(segment, lit: segment < lit, isPeak: segment == lit - 1))
                            .frame(width: max(2.5, height * 0.16), height: max(1, (height - 3) / 4))
                    }
                }
            }
        }
        .frame(height: height, alignment: .bottom)
    }

    private func segmentColor(_ segment: Int, lit: Bool, isPeak: Bool) -> Color {
        guard lit else { return Color.primary.opacity(0.15) }
        let base: Color = segment < 2 ? .green : (segment == 2 ? .yellow : .red)
        return isPeak ? base : base.opacity(0.65)
    }

    private func wavePath(_ date: Date) -> some View {
        let width = CGFloat(barCount) * 4.5
        let mid = height / 2
        let steps = max(2, barCount * 4)
        let phase = date.timeIntervalSinceReferenceDate * 3.0
        let path = Path { path in
            for step in 0...steps {
                let fraction = Double(step) / Double(steps)
                let index = min(barCount - 1, Int(fraction * Double(barCount)))
                let amplitude = level(index, date: date)
                let y = mid + CGFloat(sin(fraction * Double.pi * 4 + phase) * Double(amplitude) * Double(height / 2 - 1))
                let point = CGPoint(x: CGFloat(fraction) * width, y: y)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        return path.stroke(tint, lineWidth: 1.5)
            .frame(width: width, height: height)
    }
}

/// One line of track text, optionally scrolling when it overflows its slot.
struct MarqueeText: View {
    var text: String
    var width: CGFloat = 170
    var scrolling: Bool = false
    var font: Font = .body
    var textAlignment: Alignment = .leading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredWidth: CGFloat = 0
    @State private var animate = false

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .font(font)
                .fixedSize(horizontal: true, vertical: false)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { measuredWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { _, newValue in measuredWidth = newValue }
                    }
                )
                .opacity(0)

            if scrolling && measuredWidth > width && !reduceMotion {
                HStack(spacing: 40) {
                    Text(text).font(font).fixedSize(horizontal: true, vertical: false).lineLimit(1)
                    Text(text).font(font).fixedSize(horizontal: true, vertical: false).lineLimit(1)
                }
                .offset(x: animate ? -(measuredWidth + 40) : 0)
                .animation(
                    .linear(duration: Double(max(measuredWidth, 1)) / 40).repeatForever(autoreverses: false),
                    value: animate
                )
            } else {
                Text(text).font(font).lineLimit(1).truncationMode(.tail)
                    .frame(width: width, alignment: textAlignment)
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
/// Captured SwiftUI openSettings action so AppKit code can open the
/// Settings scene. sendAction(showSettingsWindow:) has no responder in
/// an agent app with no main menu, so AppKit alone cannot open it.
enum SettingsOpener {
    static var open: (() -> Void)?
}

struct SettingsOpenCapture: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { SettingsOpener.open = { openSettings() } }
    }
}

struct MenuBarView: View {
    @EnvironmentObject private var coordinator: Coordinator
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var analyzer: SpectrumAnalyzer

    var onControlFrames: ([String: CGRect]) -> Void = { _ in }

    @State private var artworkImage: NSImage?

    private var pausedWithTrack: Bool {
        coordinator.state.hasSession && !coordinator.state.isPlaying
    }

    var body: some View {
        Group {
        if settings.pausedMenuBarDisplay == .appIcon && pausedWithTrack {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
        } else {
        HStack(spacing: 6) {
            if settings.showArtwork {
                artworkView
            }
            if settings.showTitle, let track = coordinator.state.track {
                MarqueeText(
                    text: track.menuBarText(settings.titleDetail),
                    width: CGFloat(settings.titleWidth),
                    scrolling: settings.marquee,
                    font: settings.menuBarFont
                )
            }
            if settings.menuBarVisualizer {
                VisualizerView(style: settings.menuBarVisualizerStyle, bands: analyzer.isRunning ? analyzer.bands : [], playing: coordinator.state.isPlaying, barCount: 5, height: 14, tint: settings.menuBarTintColor)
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
        }
        }
        .opacity(settings.pausedMenuBarDisplay == .dim && pausedWithTrack ? 0.45 : 1)
        .grayscale(settings.pausedMenuBarDisplay == .dim && pausedWithTrack ? 1 : 0)
        .padding(.horizontal, 4)
        .background(SettingsOpenCapture())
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
        if settings.menuBarVisualizer { return true }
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
struct ControlFramesKey: PreferenceKey {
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
