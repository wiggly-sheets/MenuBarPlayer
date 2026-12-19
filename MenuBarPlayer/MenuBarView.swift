import AppKit
import CoreImage
import SwiftUI

/// Main-run-loop timer driving the popover visualizer and seek bar at 60 fps
/// in common run-loop modes, matching the menu bar overlay.
@MainActor
final class VisualizerClock: ObservableObject {
    @Published private(set) var date = Date()
    private var timer: Timer?

    func start(framesPerSecond: Double) {
        guard timer == nil else { return }
        date = Date()
        let t = Timer(timeInterval: 1.0 / max(1, framesPerSecond), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.date = Date() }
        }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        date = Date()
    }
}

struct VisualizerTickView<Content: View>: View {
    let active: Bool
    let framesPerSecond: Double
    @ViewBuilder let content: (Date) -> Content
    @StateObject private var clock = VisualizerClock()

    var body: some View {
        content(active ? clock.date : Date())
            .onAppear { syncClock() }
            .onChange(of: active) { _, _ in syncClock() }
            .onDisappear { clock.stop() }
    }

    private func syncClock() {
        if active {
            clock.start(framesPerSecond: framesPerSecond)
        } else {
            clock.stop()
        }
    }
}

/// One visualizer, twelve styles. Live spectrum bands when the tap runs,
/// synthesized motion otherwise.
///
/// Drawn on a single Canvas while playing: one layer, no per-bar view
/// diffing. The timer is not created when playback stops, so an idle
/// menu bar item costs no wakeups for a static frame.
struct VisualizerView: View {
    var style: VisualizerStyle
    var playing: Bool
    var barCount: Int = 5
    var height: CGFloat = 14
    var tint: Color = .primary
    var framesPerSecond: Double = 30

    @EnvironmentObject private var spectrum: SpectrumDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var clock = VisualizerClock()
    @State private var peaks: [CGFloat] = []
    @State private var peakDates: [Date] = []

    private var bands: [Float] {
        spectrum.isRunning ? spectrum.bands : []
    }

    private var barWidth: CGFloat { VisualizerGeometry.barWidth(style: style, height: height) }
    private var canvasWidth: CGFloat { VisualizerGeometry.canvasWidth(style: style, barCount: barCount, height: height) }

    private var animating: Bool {
        playing && !reduceMotion
    }

    var body: some View {
        Group {
            if animating {
                canvas(date: clock.date)
            } else {
                canvas(date: .now)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
        .onAppear { syncClock() }
        .onChange(of: playing) { _, _ in syncClock() }
        .onChange(of: reduceMotion) { _, _ in syncClock() }
        .onDisappear { clock.stop() }
        .onChange(of: spectrum.bands) { _, newBands in
            if style == .retro { updatePeaks(newBands) }
        }
    }

    private func syncClock() {
        if animating {
            clock.start(framesPerSecond: framesPerSecond)
        } else {
            clock.stop()
        }
    }

    private func canvas(date: Date) -> some View {
        let frameLevels = (0..<barCount).map { level($0, date: date) }
        return Canvas { graphics, size in
            draw(levels: frameLevels, date: date, in: graphics, size: size)
        }
        .frame(width: canvasWidth, height: height)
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
                    let amplitude = levelAt(fraction, levels: levels)
                    let y = mid + CGFloat(sin(fraction * Double.pi * 4 + phase) * sqrt(Double(amplitude)) * Double(height / 2 - 1))
                    let point = CGPoint(x: CGFloat(fraction) * size.width, y: y)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            context.stroke(path, with: .color(tint), lineWidth: 1.5)
        case .orbit:
            // Wide ellipse ring turning in place: bold arcs ride a faint
            // full ellipse, arc length follows each band's level, flares
            // jut outward. Ellipse fills the wide footprint so the ring
            // actually renders larger instead of a height-capped circle.
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let rx = size.width / 2 - 1
            let ry = size.height / 2 - 0.5
            let ringScale: CGFloat = 0.55
            let ringRX = rx * ringScale
            let ringRY = ry * ringScale
            let segments = barCount * 3
            let rotation = date.timeIntervalSinceReferenceDate * 0.9
            let baseRing = Path(ellipseIn: CGRect(x: center.x - ringRX, y: center.y - ringRY, width: ringRX * 2, height: ringRY * 2))
            context.stroke(baseRing, with: .color(tint.opacity(0.25)), lineWidth: 1.5)
            for segment in 0..<segments {
                let fraction = Double(segment) / Double(segments)
                let index = min(barCount - 1, Int(fraction * Double(barCount)))
                let start = rotation + fraction * Double.pi * 2
                let sweep = (Double.pi * 2 / Double(segments)) * (0.3 + 0.7 * Double(levels[index]))
                let arc = Path { path in
                    let steps = 8
                    for step in 0...steps {
                        let angle = start + sweep * Double(step) / Double(steps)
                        let point = CGPoint(x: center.x + CGFloat(cos(angle)) * ringRX, y: center.y + CGFloat(sin(angle)) * ringRY)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                context.stroke(arc, with: .color(tint), lineWidth: 3)
                // Solar flares: tapered spikes jutting off the arc,
                // two per segment, length follows the band level.
                for flareFraction in [0.3, 0.7] {
                    let flareAngle = start + sweep * flareFraction
                    let flareScale = min(1.0, ringScale + (1 - ringScale) * (0.1 + 1.8 * Double(levels[index])))
                    let inner = CGPoint(x: center.x + CGFloat(cos(flareAngle)) * ringRX, y: center.y + CGFloat(sin(flareAngle)) * ringRY)
                    let tip = CGPoint(x: center.x + CGFloat(cos(flareAngle)) * rx * CGFloat(flareScale), y: center.y + CGFloat(sin(flareAngle)) * ry * CGFloat(flareScale))
                    let tangent = CGPoint(x: CGFloat(-sin(flareAngle)) * rx, y: CGFloat(cos(flareAngle)) * ry)
                    let tangentLength = max(0.001, hypot(tangent.x, tangent.y))
                    let perp = CGPoint(x: -tangent.y / tangentLength, y: tangent.x / tangentLength)
                    let baseHalf = CGFloat(0.7 + 0.9 * Double(levels[index]))
                    var flare = Path()
                    flare.move(to: CGPoint(x: inner.x + perp.x * baseHalf, y: inner.y + perp.y * baseHalf))
                    flare.addLine(to: CGPoint(x: inner.x - perp.x * baseHalf, y: inner.y - perp.y * baseHalf))
                    flare.addLine(to: tip)
                    flare.closeSubpath()
                    context.fill(flare, with: .color(tint))
                }
            }
        case .scope:
            // Lissajous oscilloscope: low bands steer X, high bands steer Y.
            let averages = VisualizerGeometry.scopeAverages(levels)
            let scaleX = 0.55 + 0.45 * Double(averages.low)
            let scaleY = 0.55 + 0.45 * Double(averages.high)
            let fx = 3.0
            let fy = 2.0
            let ampX = Double(size.width / 2 - 1) * scaleX
            let ampY = Double(size.height / 2 - 1) * scaleY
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
            context.stroke(scopePath, with: .color(tint), lineWidth: 1.5)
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
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            for blob in 0..<4 {
                let seed = hash01(blob * 7 + 3)
                let speed = 0.06 + 0.14 * seed
                let centerY = size.height * CGFloat(0.18 + 0.64 * hash01(blob * 11 + 2))
                let cy = centerY + CGFloat(sin(now * speed + seed * 6.28)) * size.height * (0.14 + 0.10 * CGFloat(hash01(blob * 19 + 9)))
                let cx = size.width * CGFloat(0.12 + 0.76 * hash01(blob * 13 + 5)) + CGFloat(sin(now * 0.07 + Double(blob) * 2.2)) * size.width * 0.03
                let radius = size.height * (0.32 + 0.12 * avg) * (0.62 + 0.72 * CGFloat(hash01(blob * 29 + 4))) * CGFloat(1 + 0.05 * sin(now * 0.25 + seed * 6.28))
                let color = colors[blob % colors.count]
                let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                let gradient = Gradient(colors: [color.opacity(0.75), color.opacity(0)])
                let shading = GraphicsContext.Shading.radialGradient(gradient, center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: radius)
                context.fill(Path(ellipseIn: rect), with: shading)
                context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.65)), lineWidth: 1.25)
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
        case .vinyl:
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let radius = min(size.width, size.height) / 2 - 1.25 + avg * 0.4
            let rotation = date.timeIntervalSinceReferenceDate * 1.4
            let discColor = Color(red: 0.1, green: 0.1, blue: 0.11)
            let record = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(record, with: .color(discColor))
            context.stroke(record, with: .color(tint.opacity(0.6)), lineWidth: 1.25)
            for groove in 0..<3 {
                let grooveRadius = radius * (0.55 + 0.13 * CGFloat(groove))
                let ring = Path(ellipseIn: CGRect(x: center.x - grooveRadius, y: center.y - grooveRadius, width: grooveRadius * 2, height: grooveRadius * 2))
                context.stroke(ring, with: .color(Color.white.opacity(0.22)), lineWidth: 0.75)
            }
            let sheen = Path { path in path.addArc(center: center, radius: radius * 0.88, startAngle: .radians(rotation), endAngle: .radians(rotation + 1.1), clockwise: false) }
            context.stroke(sheen, with: .color(Color.white.opacity(0.5)), lineWidth: 1.25)
            let labelRadius = radius * 0.38
            let label = Path(ellipseIn: CGRect(x: center.x - labelRadius, y: center.y - labelRadius, width: labelRadius * 2, height: labelRadius * 2))
            context.fill(label, with: .color(tint))
            let marker = CGPoint(x: center.x + cos(CGFloat(rotation)) * labelRadius * 0.7, y: center.y + sin(CGFloat(rotation)) * labelRadius * 0.7)
            context.fill(Path(ellipseIn: CGRect(x: marker.x - 0.8, y: marker.y - 0.8, width: 1.6, height: 1.6)), with: .color(Color.white.opacity(0.55)))
            let holeRadius = max(1, radius * 0.09)
            context.fill(Path(ellipseIn: CGRect(x: center.x - holeRadius, y: center.y - holeRadius, width: holeRadius * 2, height: holeRadius * 2)), with: .color(discColor))
            // Tonearm stays still: fixed pivot and needle rest on the
            // record surface while the disc spins beneath it.
            let pivot = CGPoint(x: size.width - 2.5, y: 2.5)
            let needleAngle: CGFloat = -0.55
            let needleRadius = (min(size.width, size.height) / 2 - 0.25) * 0.82
            let needle = CGPoint(x: center.x + cos(needleAngle) * needleRadius, y: center.y + sin(needleAngle) * needleRadius)
            let counterweight = CGPoint(x: pivot.x + (pivot.x - needle.x) * 0.18, y: pivot.y + (pivot.y - needle.y) * 0.18)
            var armPath = Path()
            armPath.move(to: counterweight)
            armPath.addLine(to: pivot)
            armPath.addLine(to: needle)
            context.stroke(armPath, with: .color(tint), lineWidth: 1.25)
            context.fill(Path(ellipseIn: CGRect(x: pivot.x - 1.6, y: pivot.y - 1.6, width: 3.2, height: 3.2)), with: .color(tint))
            context.fill(Path(ellipseIn: CGRect(x: needle.x - 0.9, y: needle.y - 0.9, width: 1.8, height: 1.8)), with: .color(Color.white.opacity(0.9)))
        // Unfinished: hidden from pickers until it matches the reference.
        case .pulsar:
            // Stacked contour lines: one jagged pulse per row, shifted
            // slightly right toward the top rows so ridges travel, flat
            // tails at both edges, upward-only displacement.
            let rows = max(8, min(24, Int((size.height / 1.55).rounded())))
            let spacing = size.height * 0.60 / CGFloat(max(1, rows - 1))
            let topBaseline = size.height * 0.36
            let maxAmplitude = topBaseline - size.height * 0.04
            let minAmplitude = size.height * 0.035
            let lineWidth = min(0.6, spacing * 0.52)
            let steps = 64
            let contour: [(u: Double, h: Double)] = [
                (0.08, 0.0), (0.13, 0.08), (0.17, 0.15), (0.215, 0.08), (0.26, 0.30),
                (0.305, 0.20), (0.355, 0.52), (0.40, 0.32), (0.445, 0.74), (0.475, 0.58),
                (0.495, 1.0), (0.52, 0.60), (0.555, 0.80), (0.60, 0.50), (0.65, 0.62),
                (0.70, 0.30), (0.76, 0.34), (0.82, 0.12), (0.88, 0.08), (0.92, 0.0)
            ]
            let energy = levels.isEmpty ? 0.5 : Double(levels.reduce(0, +)) / Double(levels.count)
            let liveGain = CGFloat(0.30 + 0.70 * pow(energy, 0.6))
            // Live spectrum bends shoulder heights; capped so the centre
            // peak stays tallest whatever the bands do.
            let liveContour: [(u: Double, h: Double)] = contour.map { point in
                let band = min(1, max(0, (point.u - 0.08) / 0.84))
                let level = Double(levelAt(band, levels: levels))
                return (point.u, point.h * (0.35 + 0.65 * level))
            }
            // Cap every shoulder at 92% of the (possibly lowered) centre
            // peak so the middle spike always stays tallest.
            let centreCapped: [(u: Double, h: Double)] = liveContour.enumerated().map { index, point in
                index == 10 ? point : (point.u, min(point.h, liveContour[10].h * 0.92))
            }
            let contourHeight: (Double) -> Double = { u in
                guard u > centreCapped[0].u, u < centreCapped[centreCapped.count - 1].u else { return 0 }
                for index in 1..<centreCapped.count where u <= centreCapped[index].u {
                    let a = centreCapped[index - 1]
                    let b = centreCapped[index]
                    return a.h + (b.h - a.h) * (u - a.u) / (b.u - a.u)
                }
                return 0
            }
            let now = date.timeIntervalSinceReferenceDate
            let drift = sin(now * 1.1) * 0.03
            for row in 0..<rows {
                let rowT = rows > 1 ? Double(row) / Double(rows - 1) : 0
                let topness = 1 - rowT
                let baseline = topBaseline + spacing * CGFloat(row)
                let amplitude = (maxAmplitude - minAmplitude) * CGFloat(pow(topness, 1.85)) + minAmplitude
                let phase = (topness - 0.5) * 0.05 + drift
                let path = Path { path in
                    for step in 0...steps {
                        let fraction = Double(step) / Double(steps)
                        let base = contourHeight(fraction - phase)
                        let ripple = sin(fraction * Double.pi * 4 + now * 2.2 - Double(row) * 0.7) * 0.08 * base
                        let disp = (base + ripple) * Double(liveGain * amplitude)
                        let point = CGPoint(x: CGFloat(fraction) * size.width, y: baseline - CGFloat(disp))
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                // Upper rows fade a little, like the reference stack.
                context.stroke(path, with: .color(tint.opacity(0.6 + 0.4 * rowT)), lineWidth: lineWidth)
            }
        case .helix:
            // DNA double helix: two strands scroll continuously, rungs
            // link them, amplitude follows the music.
            let now = date.timeIntervalSinceReferenceDate
            let midY = size.height / 2
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let twist = now * 1.2
            let steps = 48
            let strandPoint: (Double, Double) -> CGPoint = { fraction, phase in
                let level = levelAt(fraction, levels: levels)
                let amp = (size.height / 2 - 1) * CGFloat(0.45 + 0.55 * Double(max(level, avg * 0.6)))
                let y = midY + CGFloat(sin(fraction * Double.pi * 4 + twist + phase)) * amp
                return CGPoint(x: CGFloat(fraction) * size.width, y: y)
            }
            for strand in 0..<2 {
                let phase = Double(strand) * Double.pi
                let path = Path { path in
                    for step in 0...steps {
                        let point = strandPoint(Double(step) / Double(steps), phase)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                context.stroke(path, with: .color(tint), lineWidth: 1.5)
            }
            // Rungs travel the same direction as the strands scroll
            // (pattern moves toward smaller fractions as twist grows),
            // so rungs and strands read as one moving structure.
            let travel = (twist / (Double.pi * 4)).truncatingRemainder(dividingBy: 1)
            var rung = 0
            while Double(rung) * 0.12 <= 1 {
                let shifted = Double(rung) * 0.12 - travel
                let fraction = shifted - floor(shifted)
                let a = strandPoint(fraction, 0)
                let b = strandPoint(fraction, Double.pi)
                var rungPath = Path()
                rungPath.move(to: a)
                rungPath.addLine(to: b)
                context.stroke(rungPath, with: .color(tint.opacity(0.45)), lineWidth: 1)
                rung += 1
            }
        case .shell:
            // Fractal shell: a smooth spiral forever coiling
            // into itself and uncoiling back out. It contracts
            // and twists toward the core, then swells and unwinds
            // back to full spread. A smaller echo spirals inside
            // it. No head: the outer end tapers smoothly.
            let now = date.timeIntervalSinceReferenceDate
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let beat = CGFloat(0.5 + 0.5 * cos(now * 0.55))
            let contract = (0.45 + 0.55 * beat) * CGFloat(1 + 0.05 * Double(avg))
            // Ellipse radii: the spiral fills the wide footprint
            // instead of being capped by the frame height.
            let radiiX = size.width / 2 - 1.5
            let radiiY = size.height / 2 - 1.5
            let rotation = now * 0.5 + sin(now * 0.7) * 0.6
            let span = Double.pi * (3.3 - 0.6 * Double(beat))
            let maxLine = max(2.0, size.height * 0.2)
            let steps = 36
            for echo in 0..<2 {
                let echoScale: CGFloat = echo == 0 ? 1 : 0.45
                let echoRotation = rotation + Double(echo) * 0.9
                let opacity: Double = echo == 0 ? 1 : 0.3
                let pointAt: (Double) -> CGPoint = { t in
                    let angle = echoRotation + t * span
                    let scale = contract * echoScale * CGFloat(pow(0.5, t))
                    return CGPoint(x: center.x + cos(CGFloat(angle)) * radiiX * scale, y: center.y + sin(CGFloat(angle)) * radiiY * scale)
                }
                for step in 0..<steps {
                    let t0 = Double(step) / Double(steps)
                    let t1 = Double(step + 1) / Double(steps)
                    let midT = (t0 + t1) / 2
                    let taperIn = 0.35 + 0.65 * min(1, midT * 6)
                    let lineWidth = max(0.6, maxLine * echoScale * CGFloat(1 - 0.85 * midT) * CGFloat(taperIn))
                    var segment = Path()
                    segment.move(to: pointAt(t0))
                    segment.addLine(to: pointAt(t1))
                    context.stroke(segment, with: .color(tint.opacity(opacity)), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                }
            }
        case .orb:
            // Morphing orb: latitude rings flow pole to pole while
            // the whole sphere squashes and swells, like the
            // reference morphing ring-sphere.
            let now = date.timeIntervalSinceReferenceDate
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let beat = CGFloat(0.5 + 0.5 * cos(now * 0.5))
            let squash = 0.55 + 0.45 * beat
            let rings = max(8, min(22, Int(size.height / 1.1)))
            for ring in 0..<rings {
                let flow = (Double(ring) / Double(rings) + now * 0.045).truncatingRemainder(dividingBy: 1)
                let y = -1 + 2 * flow
                let geometry = VisualizerGeometry.orbRing(
                    width: size.width, height: size.height, average: avg,
                    y: y, squash: squash, beat: beat
                )
                if geometry.radiusX < 0.8 { continue }
                let cy = center.y + geometry.offsetY
                let hue = (flow * 0.85 + now * 0.03).truncatingRemainder(dividingBy: 1)
                let color = Color(hue: hue, saturation: 0.75, brightness: 0.9)
                let rect = CGRect(
                    x: center.x - geometry.radiusX, y: cy - geometry.radiusY,
                    width: geometry.radiusX * 2, height: geometry.radiusY * 2
                )
                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 0.9)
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
        if let value = VisualizerGeometry.sample(bands, index: index, count: barCount) {
            return min(1, max(0.08, value))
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

    var onControlFrames: ([String: CGRect]) -> Void = { _ in }
    var onDimmedChange: () -> Void = {}

    @State private var artworkImage: NSImage?
    @State private var dimmedArtworkImage: NSImage?

    private var paused: Bool {
        !coordinator.state.isPlaying
    }

    private var dimmed: Bool {
        settings.pausedMenuBarDisplay == .dim && paused
    }

    static func dimmedArtwork(_ image: NSImage) -> NSImage? {
        guard let tiff = image.tiffRepresentation, let input = CIImage(data: tiff) else { return nil }
        let controls = CIFilter(name: "CIColorControls")
        controls?.setValue(input, forKey: kCIInputImageKey)
        controls?.setValue(0.0, forKey: kCIInputSaturationKey)
        guard let grey = controls?.outputImage else { return nil }
        let alpha = CIFilter(name: "CIColorMatrix")
        alpha?.setValue(grey, forKey: kCIInputImageKey)
        alpha?.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.45), forKey: "inputAVector")
        guard let output = alpha?.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: image.size)
    }

    var body: some View {
        Group {
        if settings.pausedMenuBarDisplay == .appIcon && paused {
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
                let text = track.menuBarText(
                    songTitle: settings.showSongTitle,
                    artist: settings.showArtist,
                    album: settings.showAlbum
                )
                let font = MenuBarTypography.font(fontName: settings.menuBarFontName, size: settings.menuBarFontSize)
                let width = max(1, min(CGFloat(settings.titleWidth), MenuBarTypography.width(text, font: font)))
                if !text.isEmpty {
                    if settings.marquee {
                        Color.clear
                            .frame(width: width, height: 18)
                            .background(frameReader("title"))
                    } else {
                        MarqueeText(
                            text: text,
                            width: width,
                            scrolling: false,
                            font: settings.menuBarFont
                        )
                        .foregroundStyle(dimmed ? Color.primary.opacity(0.45) : Color.primary)
                    }
                }
            }
            if settings.menuBarVisualizer {
                Color.clear
                    .frame(width: VisualizerGeometry.canvasWidth(style: settings.menuBarVisualizerStyle, barCount: 5, height: 14), height: 14)
                    .background(frameReader("visualizer"))
            }
            if settings.showControls {
                controlsView
                    .foregroundStyle(dimmed ? Color.primary.opacity(0.45) : Color.primary)
            }
            if !showsAnything {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(dimmed ? 0.16 : 0.35))
            }
        }
        }
        }
        .padding(.horizontal, 4)
        .background(SettingsOpenCapture())
        .frame(height: 22)
        .task(id: coordinator.state.track?.artworkURL) {
            let url = coordinator.state.track?.artworkURL
            artworkImage = nil
            dimmedArtworkImage = nil
            guard let url else { return }
            let image = await ArtworkStore.shared.smallImage(for: url)
            guard !Task.isCancelled, coordinator.state.track?.artworkURL == url else { return }
            artworkImage = image
            dimmedArtworkImage = image.flatMap(Self.dimmedArtwork)
        }
        .coordinateSpace(name: "statusRoot")
        .onPreferenceChange(ControlFramesKey.self) { onControlFrames($0) }
        .onChange(of: dimmed, initial: true) { _, _ in onDimmedChange() }
    }

    private var showsAnything: Bool {
        if settings.showArtwork { return true }
        if settings.showTitle, let track = coordinator.state.track {
            let text = track.menuBarText(songTitle: settings.showSongTitle, artist: settings.showArtist, album: settings.showAlbum)
            if !text.isEmpty { return true }
        }
        if settings.menuBarVisualizer { return true }
        if settings.showControls { return true }
        return false
    }

    private var artworkView: some View {
        Group {
        if let shown = dimmed ? dimmedArtworkImage : artworkImage {
            Image(nsImage: shown)
                .interpolation(.high)
                .resizable()
                .scaledToFill()
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if coordinator.state.track != nil {
            Image(systemName: "music.note")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(dimmed ? 0.16 : 0.35))
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(dimmed ? 0.16 : 0.35))
                .frame(width: 18, height: 18)
        }
        }
    }

    private var controlsView: some View {
        HStack(spacing: 3) {
            Button { coordinator.send(.previous) } label: {
                Image(systemName: "backward.fill").font(.system(size: 9))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .background(frameReader("prev"))
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canSend(.previous))
            .help("Previous")
            Button { coordinator.send(.playPause) } label: {
                Image(systemName: coordinator.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .background(frameReader("play"))
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canSend(.playPause))
            .help(coordinator.state.isPlaying ? "Pause" : "Play")
            Button { coordinator.send(.next) } label: {
                Image(systemName: "forward.fill").font(.system(size: 9))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .background(frameReader("next"))
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.canSend(.next))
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
