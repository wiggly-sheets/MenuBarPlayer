import AppKit
import SwiftUI

/// One visualizer, six styles. Live spectrum bands when the tap runs,
/// synthesized motion otherwise.
///
/// Drawn on a single Canvas at 60fps while playing: one layer, no
/// per-bar view diffing. The timeline pauses when playback stops, so
/// an idle menu bar item costs no wakeups for a static frame.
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

    private var barWidth: CGFloat { style == .retro ? max(2.5, height * 0.16) : 2.5 }
    private var canvasWidth: CGFloat {
        switch style {
        case .wave: return CGFloat(barCount) * 4.5
        case .orbit, .scope: return height * 1.5
        default: return CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * 2
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || !playing)) { context in
            let date = context.date
            let frameLevels = (0..<barCount).map { level($0, date: date) }
            Canvas { graphics, size in
                draw(levels: frameLevels, date: date, in: graphics, size: size)
            }
            .frame(width: canvasWidth, height: height)
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .onChange(of: bands) { _, newBands in updatePeaks(newBands) }
    }

    private func draw(levels: [CGFloat], date: Date, in context: GraphicsContext, size: CGSize) {
        switch style {
        case .spectrum:
            for index in levels.indices {
                let h = barHeight(levels[index])
                let rect = CGRect(x: CGFloat(index) * (barWidth + 2), y: size.height - h, width: barWidth, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: min(barWidth / 2, h / 2)), with: .color(tint))
            }
        case .mirror:
            for index in levels.indices {
                let h = barHeight(levels[index])
                let rect = CGRect(x: CGFloat(index) * (barWidth + 2), y: (size.height - h) / 2, width: barWidth, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: min(barWidth / 2, h / 2)), with: .color(tint))
            }
        case .retro:
            // Bottom-up LED stack per band: segments light from the floor
            // as the level rises, with a short peak hold so the top lit
            // segment visibly bumps and falls instead of jittering.
            let segmentHeight = max(1, (height - 3) / 4)
            for index in levels.indices {
                let lit = min(4, max(0, Int((retroLevel(index, base: levels[index], date: date) * 4).rounded())))
                for segment in 0..<4 {
                    // Segment 0 is the bottom row, 3 the top.
                    let rect = CGRect(
                        x: CGFloat(index) * (barWidth + 2),
                        y: CGFloat(3 - segment) * (segmentHeight + 1),
                        width: barWidth,
                        height: segmentHeight
                    )
                    let color = segmentColor(segment, lit: segment < lit, isPeak: segment == lit - 1)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(0.75, segmentHeight / 2)), with: .color(color))
                }
            }
        case .wave:
            let mid = height / 2
            let steps = max(2, barCount * 4)
            let phase = date.timeIntervalSinceReferenceDate * 3.0
            let path = Path { path in
                for step in 0...steps {
                    let fraction = Double(step) / Double(steps)
                    let index = min(barCount - 1, Int(fraction * Double(barCount)))
                    let amplitude = levels[index]
                    let y = mid + CGFloat(sin(fraction * Double.pi * 4 + phase) * Double(amplitude) * Double(height / 2 - 1))
                    let point = CGPoint(x: CGFloat(fraction) * size.width, y: y)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            context.stroke(path, with: .color(tint), lineWidth: 1.5)
        case .orbit:
            // Retro tunnel: radial bars spinning around the centre.
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let maxRadius = min(size.width, size.height) / 2 - 1
            let inner = maxRadius * 0.42
            let segments = barCount * 3
            let rotation = date.timeIntervalSinceReferenceDate * 0.9
            for segment in 0..<segments {
                let fraction = Double(segment) / Double(segments)
                let index = min(barCount - 1, Int(fraction * Double(barCount)))
                let length = 1 + CGFloat(levels[index]) * max(0, maxRadius - inner)
                let angle = rotation + fraction * Double.pi * 2
                let dx = cos(CGFloat(angle))
                let dy = sin(CGFloat(angle))
                var line = Path()
                line.move(to: CGPoint(x: center.x + dx * inner, y: center.y + dy * inner))
                line.addLine(to: CGPoint(x: center.x + dx * (inner + length), y: center.y + dy * (inner + length)))
                context.stroke(line, with: .color(tint), lineWidth: 1.5)
            }
        case .scope:
            // Lissajous oscilloscope: low bands steer X, high bands steer Y.
            let highIndex = min(barCount - 1, barCount / 2)
            let fx = 2.0 + Double(levels.isEmpty ? 0.5 : levels[0]) * 2.0
            let fy = 3.0 + Double(levels.isEmpty ? 0.5 : levels[highIndex]) * 2.0
            let ampX = Double(size.width / 2 - 1)
            let ampY = Double(size.height / 2 - 1)
            let phase = date.timeIntervalSinceReferenceDate * 1.7
            let steps = 160
            let scopePath = Path { path in
                for step in 0...steps {
                    let t = Double(step) / Double(steps) * Double.pi * 2
                    let point = CGPoint(
                        x: size.width / 2 + CGFloat(sin(t * fx + phase) * ampX),
                        y: size.height / 2 + CGFloat(sin(t * fy) * ampY)
                    )
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            context.stroke(scopePath, with: .color(tint), lineWidth: 1.25)
        }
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

    private func retroLevel(_ index: Int, base: CGFloat, date: Date) -> CGFloat {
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

    private func segmentColor(_ segment: Int, lit: Bool, isPeak: Bool) -> Color {
        guard lit else { return Color.primary.opacity(0.15) }
        let base: Color = segment < 2 ? .green : (segment == 2 ? .yellow : .red)
        return isPeak ? base : base.opacity(0.65)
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
