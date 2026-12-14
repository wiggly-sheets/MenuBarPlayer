import AppKit
import SwiftUI

/// One visualizer, twelve styles. Live spectrum bands when the tap runs,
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
        case .pulsar: return CGFloat(barCount) * 5
        case .orbit, .vinyl: return height * 2.2
        case .scope: return height * 1.5
        case .aurora: return height * 2.4
        case .skyline: return height * 3.2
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
            // Retro tunnel: elliptical radial bars spinning around the centre.
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radiusX = size.width / 2 - 1
            let radiusY = size.height / 2 - 1
            let innerScale: CGFloat = 0.38
            let segments = barCount * 3
            let rotation = date.timeIntervalSinceReferenceDate * 0.9
            for segment in 0..<segments {
                let fraction = Double(segment) / Double(segments)
                let index = min(barCount - 1, Int(fraction * Double(barCount)))
                let outerScale = innerScale + (1 - innerScale) * (0.3 + 0.7 * CGFloat(levels[index]))
                let angle = rotation + fraction * Double.pi * 2
                let dx = cos(CGFloat(angle))
                let dy = sin(CGFloat(angle))
                var line = Path()
                line.move(to: CGPoint(x: center.x + dx * radiusX * innerScale, y: center.y + dy * radiusY * innerScale))
                line.addLine(to: CGPoint(x: center.x + dx * radiusX * outerScale, y: center.y + dy * radiusY * outerScale))
                context.stroke(line, with: .color(tint), lineWidth: 2)
            }
        case .scope:
            // Lissajous oscilloscope: low bands steer X, high bands steer Y.
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let scale = 0.55 + 0.45 * Double(avg)
            let fx = 3.0
            let fy = 2.0
            let ampX = Double(size.width / 2 - 1) * scale
            let ampY = Double(size.height / 2 - 1) * scale
            let phase = date.timeIntervalSinceReferenceDate * 0.9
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
        case .aurora:
            let now = date.timeIntervalSinceReferenceDate
            let palette: [Color] = [Color(red: 0.35, green: 0.95, blue: 0.55), Color(red: 0.25, green: 0.75, blue: 0.85), Color(red: 0.65, green: 0.4, blue: 0.95)]
            for layer in 0..<3 {
                let baseY = size.height * (0.72 - 0.18 * CGFloat(layer))
                let drift = now * (0.7 + 0.25 * Double(layer))
                let path = Path { path in
                    let steps = 48
                    for step in 0...steps {
                        let fraction = Double(step) / Double(steps)
                        let level = CGFloat(levelAt(fraction, levels: levels))
                        let wave = sin(fraction * Double.pi * (3 + Double(layer)) + drift + Double(layer) * 2.1)
                            + 0.5 * sin(fraction * Double.pi * 9 - drift * 1.4)
                        let y = baseY - CGFloat(wave) * size.height * (0.14 + 0.22 * level)
                        let point = CGPoint(x: CGFloat(fraction) * size.width, y: y)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    path.addLine(to: CGPoint(x: 0, y: size.height))
                    path.closeSubpath()
                }
                let gradient = Gradient(colors: [palette[layer].opacity(0.55), palette[layer].opacity(0)])
                let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: CGPoint(x: size.width / 2, y: size.height), endPoint: CGPoint(x: size.width / 2, y: 0))
                context.fill(path, with: shading)
            }
        case .lava:
            let now = date.timeIntervalSinceReferenceDate
            let colors: [Color] = [Color(red: 1, green: 0.48, blue: 0.09), Color(red: 0.9, green: 0.23, blue: 0.18), Color(red: 1, green: 0.3, blue: 0.54), Color(red: 0.54, green: 0.31, blue: 1)]
            for blob in 0..<5 {
                let seed = hash01(blob * 7 + 3)
                let level: CGFloat = levels.isEmpty ? 0.3 : levelAt(hash01(blob * 13 + 5), levels: levels)
                let speed = 0.25 + 0.35 * Double(level) + seed * 0.15
                let centerY = size.height * CGFloat(0.18 + 0.64 * hash01(blob * 11 + 2))
                let cy = centerY + CGFloat(sin(now * speed + seed * 6.28)) * size.height * 0.28
                let cx = size.width * CGFloat(0.12 + 0.76 * hash01(blob * 13 + 5)) + CGFloat(sin(now * 0.4 + Double(blob) * 2.2)) * size.width * 0.04
                let radius = size.height * (0.26 + 0.36 * CGFloat(level)) * (0.8 + 0.3 * CGFloat(hash01(blob * 3 + 1)))
                let color = colors[blob % colors.count]
                let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                let gradient = Gradient(colors: [color.opacity(0.9), color.opacity(0)])
                let shading = GraphicsContext.Shading.radialGradient(gradient, center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: radius)
                context.fill(Path(ellipseIn: rect), with: shading)
            }
        case .fireflies:
            let now = date.timeIntervalSinceReferenceDate
            let glow = Color(red: 0.85, green: 1.0, blue: 0.45)
            for fly in 0..<24 {
                let level = CGFloat(levels.isEmpty ? 0.3 : levels[fly % levels.count])
                let driftAmp = 0.03 + 0.07 * Double(level)
                let x = size.width * CGFloat(hash01(fly * 17 + 11) + sin(now * (0.3 + hash01(fly)) + Double(fly) * 3.7) * driftAmp)
                let y = size.height * CGFloat(0.15 + 0.7 * hash01(fly * 23 + 7) + sin(now * (0.4 + hash01(fly + 40)) + Double(fly) * 5.1) * driftAmp * 0.6)
                let twinkle = 0.5 + 0.5 * sin(now * (1.5 + 2 * hash01(fly + 80)) + Double(fly) * 9.3)
                let alpha = min(1, 0.25 + 0.75 * twinkle * (0.4 + 0.6 * Double(level)))
                let radius = 0.9 + 1.6 * Double(level) * (0.5 + 0.5 * twinkle)
                let rect = CGRect(x: x - CGFloat(radius), y: y - CGFloat(radius), width: CGFloat(radius * 2), height: CGFloat(radius * 2))
                context.fill(Path(ellipseIn: rect.insetBy(dx: -CGFloat(radius) * 1.2, dy: -CGFloat(radius) * 1.2)), with: .color(glow.opacity(alpha * 0.18)))
                context.fill(Path(ellipseIn: rect), with: .color(glow.opacity(alpha)))
            }
        case .skyline:
            // Static buildings; windows flash on and off with the
            // level at their position in the spectrum.
            let windowColor = Color(red: 1, green: 0.84, blue: 0.42)
            let buildingColor = Color(red: 0.1, green: 0.1, blue: 0.11)
            let buildingWidth = max(6, size.height * 0.55)
            let count = max(1, Int(ceil(size.width / buildingWidth)))
            let slot = size.width / CGFloat(count)
            for index in 0..<count {
                let buildingH = max(3, size.height * CGFloat(0.45 + 0.45 * hash01(index * 37 + 3)))
                let x = CGFloat(index) * slot
                let rect = CGRect(x: x + 0.5, y: size.height - buildingH, width: max(1.5, slot - 1), height: buildingH)
                context.fill(Path(rect), with: .color(buildingColor))
                let centerFraction = (CGFloat(index) + 0.5) / CGFloat(count)
                let level = Double(levelAt(Double(centerFraction), levels: levels))
                var wy = size.height - buildingH + 2.0
                var row = 0
                while wy < size.height - 1.5 {
                    var wx = x + 2.0
                    var column = 0
                    while wx < x + slot - 1.5 {
                        let lit = hash01(index * 101 + column * 17 + row * 31) < level
                        let win = CGRect(x: wx, y: wy, width: 1.5, height: 1.5)
                        context.fill(Path(win), with: .color(lit ? windowColor : Color.white.opacity(0.06)))
                        wx += 3.5
                        column += 1
                    }
                    wy += 3.5
                    row += 1
                }
            }
        case .vinyl:
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let radius = min(size.width, size.height) / 2 - 0.5 + avg * 0.5
            let rotation = date.timeIntervalSinceReferenceDate * 1.4
            let discColor = Color(red: 0.1, green: 0.1, blue: 0.11)
            let record = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(record, with: .color(discColor))
            context.stroke(record, with: .color(tint.opacity(0.4)), lineWidth: 1)
            for groove in 0..<4 {
                let grooveRadius = radius * (0.58 + 0.1 * CGFloat(groove))
                let start = rotation + Double(groove) * 1.7
                let arc = Path { path in path.addArc(center: center, radius: grooveRadius, startAngle: .radians(start), endAngle: .radians(start + 4.4), clockwise: false) }
                context.stroke(arc, with: .color(Color.white.opacity(0.4)), lineWidth: 1)
            }
            let labelRadius = radius * 0.38
            let label = Path(ellipseIn: CGRect(x: center.x - labelRadius, y: center.y - labelRadius, width: labelRadius * 2, height: labelRadius * 2))
            context.fill(label, with: .color(tint))
            let marker = CGPoint(x: center.x + cos(CGFloat(rotation)) * labelRadius * 0.7, y: center.y + sin(CGFloat(rotation)) * labelRadius * 0.7)
            context.fill(Path(ellipseIn: CGRect(x: marker.x - 1.25, y: marker.y - 1.25, width: 2.5, height: 2.5)), with: .color(Color.white.opacity(0.8)))
            let holeRadius = max(1, radius * 0.09)
            context.fill(Path(ellipseIn: CGRect(x: center.x - holeRadius, y: center.y - holeRadius, width: holeRadius * 2, height: holeRadius * 2)), with: .color(discColor))
        case .pulsar:
            // Stacked pulsar-scan lines, Unknown Pleasures style: each
            // row is the level contour shifted one step, peaks merge
            // into a solid mass in the middle rows.
            let now = date.timeIntervalSinceReferenceDate
            let rows = max(6, Int(size.height / 1.6))
            let steps = 72
            let rowSpacing = size.height / CGFloat(rows)
            let amplitude = rowSpacing * 1.6
            for row in 0..<rows {
                let baseline = CGFloat(row) * rowSpacing + rowSpacing * 0.8
                let phase = now * 1.1 + Double(row) * 0.55
                let path = Path { path in
                    for step in 0...steps {
                        let fraction = Double(step) / Double(steps)
                        let shifted = fraction + Double(row) * 0.012
                        let wrapped = shifted - floor(shifted)
                        let level = Double(levelAt(wrapped, levels: levels))
                        let envelope = pow(sin(fraction * Double.pi), 1.2)
                        let ripple = 0.18 * sin(fraction * Double.pi * 5 + phase) + 0.1 * sin(fraction * Double.pi * 11 - phase * 1.3)
                        let disp = (level * 0.9 + 0.1 + ripple * 0.15) * envelope * Double(amplitude)
                        let point = CGPoint(x: CGFloat(fraction) * size.width, y: baseline - CGFloat(disp))
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                context.stroke(path, with: .color(Color.primary.opacity(0.9)), lineWidth: 0.6)
            }
        }
    }

    /// Deterministic 0...1 hash from an integer seed (no RNG state).
    private func hash01(_ seed: Int) -> Double {
        let value = sin(Double(seed) * 12.9898) * 43758.5453
        return value - floor(value)
    }

    private func levelAt(_ fraction: Double, levels: [CGFloat]) -> CGFloat {
        guard !levels.isEmpty else { return 0 }
        let scaled = min(1, max(0, fraction)) * Double(levels.count - 1)
        let lower = Int(scaled)
        let upper = min(levels.count - 1, lower + 1)
        let blend = CGFloat(scaled - Double(lower))
        return levels[lower] * (1 - blend) + levels[upper] * blend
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
