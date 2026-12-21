import AppKit
import QuartzCore

enum VisualizerGeometry {
    static func barWidth(style: VisualizerStyle, height: CGFloat) -> CGFloat {
        style == .retro ? max(2.5, height * 0.16) : 2.5
    }

    static func canvasWidth(style: VisualizerStyle, barCount: Int, height: CGFloat) -> CGFloat {
        let barWidth = barWidth(style: style, height: height)
        switch style {
        case .wave: return CGFloat(barCount) * 4.5
        case .pulsar: return max(CGFloat(barCount) * 5, height * 2.0)
        case .orbit: return height * 3.0
        case .vinyl: return height * 1.5
        case .scope: return height * 2.4
        case .aurora: return height * 2.4
        case .helix: return height * 2.6
        case .shell: return height * 2.6
        case .orb: return height * 1.8
        default: return CGFloat(barCount) * barWidth + CGFloat(max(0, barCount - 1)) * 2
        }
    }

    /// Linearly samples spectrum bands across the bar positions.
    static func sample(_ bands: [Float], index: Int, count: Int) -> CGFloat? {
        guard !bands.isEmpty, count > 0, index >= 0, index < count else { return nil }
        guard count > 1 else { return CGFloat(bands.max() ?? 0) }
        let position = Double(index) * Double(bands.count - 1) / Double(count - 1)
        let lowerIndex = Int(position.rounded(.down))
        let upperIndex = min(bands.count - 1, lowerIndex + 1)
        let blend = CGFloat(position - Double(lowerIndex))
        let lower = CGFloat(bands[lowerIndex])
        let upper = CGFloat(bands[upperIndex])
        return lower + (upper - lower) * blend
    }

    /// Splits levels so an odd count keeps the middle band with the low half.
    static func scopeAverages(_ levels: [CGFloat]) -> (low: CGFloat, high: CGFloat) {
        guard !levels.isEmpty else { return (0.3, 0.3) }
        let lowCount = (levels.count + 1) / 2
        let low = levels.prefix(lowCount)
        let high = levels.suffix(levels.count - lowCount)
        let lowAvg = low.reduce(0, +) / CGFloat(low.count)
        let highAvg = high.isEmpty ? lowAvg : high.reduce(0, +) / CGFloat(high.count)
        return (lowAvg, highAvg)
    }

    /// Clamps one Orb latitude ring inside the canvas bounds.
    static func orbRing(
        width: CGFloat,
        height: CGFloat,
        average: CGFloat,
        y: Double,
        squash: CGFloat,
        beat: CGFloat
    ) -> (radiusX: CGFloat, radiusY: CGFloat, offsetY: CGFloat) {
        let centerXInset: CGFloat = 0.5
        let centerYInset: CGFloat = 0.5
        let maxX = max(0, width / 2 - centerXInset)
        let maxY = max(0, height / 2 - centerYInset)
        let level = min(1, max(0, average))
        let pulse = 1 + 0.08 * level
        let clampedBeat = min(1, max(0, beat))
        let radiiX = max(0, width / 2 - 1) * pulse
        let radiiY = max(0, height / 2 - 1) * pulse
        let profile = sqrt(max(0, 1 - y * y))
        let widen = 1 + 0.18 * (1 - Double(clampedBeat)) * (1 - y * y)
        let radiusX = min(maxX, radiiX * CGFloat(profile) * CGFloat(widen))
        let radiusY = min(maxY, radiiY * CGFloat(profile) * 0.42)
        let rawOffset = y * Double(radiiY * squash)
        let allowedOffset = max(0, maxY - radiusY)
        let offsetY = CGFloat(min(max(rawOffset, -Double(allowedOffset)), Double(allowedOffset)))
        return (radiusX, radiusY, offsetY)
    }
}

/// Draws the menu bar visualizer into a small bitmap outside SwiftUI.
/// Animating inside the status item's NSHostingView forces the whole host
/// to snapshot and lay out every frame; direct CALayer contents do not.
struct VisualizerPalette {
    var tint: NSColor = .labelColor
    var labelColor: NSColor = .labelColor
    var dimmed = false
}

final class MenuBarVisualizerPainter {
    var style: VisualizerStyle = .spectrum
    var barCount = 5
    var height: CGFloat = 14
    var palette = VisualizerPalette()

    private var peaks: [CGFloat] = []
    private var peakDates: [Date] = []

    private var barWidth: CGFloat { VisualizerGeometry.barWidth(style: style, height: height) }
    private var width: CGFloat { VisualizerGeometry.canvasWidth(style: style, barCount: barCount, height: height) }

    func snapshot(levels bands: [Float], playing: Bool, date: Date, scale: CGFloat) -> CGImage? {
        let pixelWidth = max(1, Int(ceil(width * scale)))
        let pixelHeight = max(1, Int(ceil(height * scale)))
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)

        if style == .retro, !bands.isEmpty {
            updatePeaks(bands, date: date)
        }
        let levels = (0..<barCount).map { level($0, date: date, bands: bands, playing: playing) }
        draw(levels: levels, bands: bands, playing: playing, date: date, in: ctx)
        return ctx.makeImage()
    }

    private func cgColor(_ color: NSColor, alpha: CGFloat = 1) -> CGColor {
        var c = color
        let baseAlpha = color.alphaComponent * alpha
        let rgb = color.usingColorSpace(.sRGB) ?? color
        if palette.dimmed {
            let r = rgb.redComponent, g = rgb.greenComponent, b = rgb.blueComponent
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            c = NSColor(srgbRed: l, green: l, blue: l, alpha: baseAlpha * 0.45)
        } else {
            c = rgb.withAlphaComponent(baseAlpha)
        }
        return (c.usingColorSpace(.sRGB) ?? c).cgColor
    }

    private func fill(_ path: CGPath, _ color: NSColor, alpha: CGFloat = 1, in ctx: CGContext) {
        ctx.addPath(path)
        ctx.setFillColor(cgColor(color, alpha: alpha))
        ctx.fillPath()
    }

    private func stroke(_ path: CGPath, _ color: NSColor, width: CGFloat, alpha: CGFloat = 1, cap: CGLineCap = .butt, in ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(cgColor(color, alpha: alpha))
        ctx.setLineWidth(width)
        ctx.setLineCap(cap)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func draw(levels: [CGFloat], bands: [Float], playing: Bool, date: Date, in ctx: CGContext) {
        let size = CGSize(width: width, height: height)
        switch style {
        case .spectrum:
            for index in levels.indices {
                let h = barHeight(levels[index])
                let rect = CGRect(x: CGFloat(index) * (barWidth + 2), y: size.height - h, width: barWidth, height: h)
                let radius = min(barWidth / 2, h / 2)
                fill(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil), palette.tint, in: ctx)
            }
        case .mirror:
            for index in levels.indices {
                let h = barHeight(levels[index])
                let rect = CGRect(x: CGFloat(index) * (barWidth + 2), y: (size.height - h) / 2, width: barWidth, height: h)
                let radius = min(barWidth / 2, h / 2)
                fill(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil), palette.tint, in: ctx)
            }
        case .retro:
            let segmentHeight = max(1, (height - 3) / 4)
            for index in levels.indices {
                let lit = min(4, max(0, Int((retroLevel(index, base: levels[index], date: date) * 4).rounded())))
                for segment in 0..<4 {
                    let rect = CGRect(
                        x: CGFloat(index) * (barWidth + 2),
                        y: CGFloat(3 - segment) * (segmentHeight + 1),
                        width: barWidth,
                        height: segmentHeight
                    )
                    let color = segmentColor(segment, lit: segment < lit, isPeak: segment == lit - 1)
                    let radius = min(0.75, segmentHeight / 2)
                    fill(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil), color, in: ctx)
                }
            }
        case .wave:
            let mid = height / 2
            let steps = max(2, barCount * 4)
            let phase = date.timeIntervalSinceReferenceDate * 3.0
            let path = CGMutablePath()
            for step in 0...steps {
                let fraction = Double(step) / Double(steps)
                let amplitude = levelAt(fraction, levels: levels)
                let y = mid + CGFloat(sin(fraction * Double.pi * 4 + phase) * sqrt(Double(amplitude)) * Double(height / 2 - 1))
                let point = CGPoint(x: CGFloat(fraction) * size.width, y: y)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            stroke(path, palette.tint, width: 1.5, in: ctx)
        case .orbit:
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let rx = size.width / 2 - 1
            let ry = size.height / 2 - 0.5
            let ringScale: CGFloat = 0.55
            let ringRX = rx * ringScale
            let ringRY = ry * ringScale
            let segments = barCount * 3
            let rotation = date.timeIntervalSinceReferenceDate * 0.9
            let baseRing = CGPath(ellipseIn: CGRect(x: center.x - ringRX, y: center.y - ringRY, width: ringRX * 2, height: ringRY * 2), transform: nil)
            stroke(baseRing, palette.tint, width: 1.5, alpha: 0.25, in: ctx)
            for segment in 0..<segments {
                let fraction = Double(segment) / Double(segments)
                let index = min(barCount - 1, Int(fraction * Double(barCount)))
                let start = rotation + fraction * Double.pi * 2
                let sweep = (Double.pi * 2 / Double(segments)) * (0.3 + 0.7 * Double(levels[index]))
                let arc = CGMutablePath()
                let steps = 8
                for step in 0...steps {
                    let angle = start + sweep * Double(step) / Double(steps)
                    let point = CGPoint(x: center.x + CGFloat(cos(angle)) * ringRX, y: center.y + CGFloat(sin(angle)) * ringRY)
                    if step == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
                }
                stroke(arc, palette.tint, width: 3, in: ctx)
                for flareFraction in [0.3, 0.7] {
                    let flareAngle = start + sweep * flareFraction
                    let flareScale = min(1.0, ringScale + (1 - ringScale) * (0.1 + 1.8 * Double(levels[index])))
                    let inner = CGPoint(x: center.x + CGFloat(cos(flareAngle)) * ringRX, y: center.y + CGFloat(sin(flareAngle)) * ringRY)
                    let tip = CGPoint(x: center.x + CGFloat(cos(flareAngle)) * rx * CGFloat(flareScale), y: center.y + CGFloat(sin(flareAngle)) * ry * CGFloat(flareScale))
                    let tangent = CGPoint(x: CGFloat(-sin(flareAngle)) * rx, y: CGFloat(cos(flareAngle)) * ry)
                    let tangentLength = max(0.001, hypot(tangent.x, tangent.y))
                    let perp = CGPoint(x: -tangent.y / tangentLength, y: tangent.x / tangentLength)
                    let baseHalf = CGFloat(0.7 + 0.9 * Double(levels[index]))
                    let flare = CGMutablePath()
                    flare.move(to: CGPoint(x: inner.x + perp.x * baseHalf, y: inner.y + perp.y * baseHalf))
                    flare.addLine(to: CGPoint(x: inner.x - perp.x * baseHalf, y: inner.y - perp.y * baseHalf))
                    flare.addLine(to: tip)
                    flare.closeSubpath()
                    fill(flare, palette.tint, in: ctx)
                }
            }
        case .scope:
            let averages = VisualizerGeometry.scopeAverages(levels)
            let scaleX = 0.55 + 0.45 * Double(averages.low)
            let scaleY = 0.55 + 0.45 * Double(averages.high)
            let fx = 3.0
            let fy = 2.0
            let ampX = Double(size.width / 2 - 1) * scaleX
            let ampY = Double(size.height / 2 - 1) * scaleY
            let phase = date.timeIntervalSinceReferenceDate * 0.9
            let path = CGMutablePath()
            let steps = 160
            for step in 0...steps {
                let t = Double(step) / Double(steps) * Double.pi * 2
                let point = CGPoint(
                    x: size.width / 2 + CGFloat(sin(t * fx + phase) * ampX),
                    y: size.height / 2 + CGFloat(sin(t * fy) * ampY)
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            stroke(path, palette.tint, width: 1.5, in: ctx)
        case .aurora:
            let now = date.timeIntervalSinceReferenceDate
            let auroraColors: [NSColor] = [
                NSColor(srgbRed: 0.35, green: 0.95, blue: 0.55, alpha: 1),
                NSColor(srgbRed: 0.25, green: 0.75, blue: 0.85, alpha: 1),
                NSColor(srgbRed: 0.65, green: 0.4, blue: 0.95, alpha: 1),
            ]
            for layer in 0..<3 {
                let baseY = size.height * (0.72 - 0.18 * CGFloat(layer))
                let drift = now * (0.7 + 0.25 * Double(layer))
                let path = CGMutablePath()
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
                let colors = [cgColor(auroraColors[layer], alpha: 0.55), cgColor(auroraColors[layer], alpha: 0)] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip()
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: size.width / 2, y: size.height), end: CGPoint(x: size.width / 2, y: 0), options: [])
                    ctx.restoreGState()
                }
            }
        case .lava:
            let now = date.timeIntervalSinceReferenceDate
            let colors: [NSColor] = [
                NSColor(srgbRed: 1, green: 0.48, blue: 0.09, alpha: 1),
                NSColor(srgbRed: 0.9, green: 0.23, blue: 0.18, alpha: 1),
                NSColor(srgbRed: 1, green: 0.3, blue: 0.54, alpha: 1),
                NSColor(srgbRed: 0.54, green: 0.31, blue: 1, alpha: 1),
            ]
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
                let ellipse = CGPath(ellipseIn: rect, transform: nil)
                let gradColors = [cgColor(color, alpha: 0.75), cgColor(color, alpha: 0)] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: gradColors, locations: nil) {
                    ctx.saveGState()
                    ctx.addPath(ellipse)
                    ctx.clip()
                    ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: cx, y: cy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: radius, options: [])
                    ctx.restoreGState()
                }
                stroke(ellipse, color, width: 1.25, alpha: 0.65, in: ctx)
            }
        case .fireflies:
            let now = date.timeIntervalSinceReferenceDate
            let glow = NSColor(srgbRed: 0.85, green: 1.0, blue: 0.45, alpha: 1)
            for fly in 0..<24 {
                let level = levels.isEmpty ? 0.3 : levels[fly % levels.count]
                let driftAmp = 0.03 + 0.07 * Double(level)
                let x = size.width * CGFloat(hash01(fly * 17 + 11) + sin(now * (0.3 + hash01(fly)) + Double(fly) * 3.7) * driftAmp)
                let y = size.height * CGFloat(0.15 + 0.7 * hash01(fly * 23 + 7) + sin(now * (0.4 + hash01(fly + 40)) + Double(fly) * 5.1) * driftAmp * 0.6)
                let twinkle = 0.5 + 0.5 * sin(now * (1.5 + 2 * hash01(fly + 80)) + Double(fly) * 9.3)
                let alpha = min(1, 0.25 + 0.75 * twinkle * (0.4 + 0.6 * Double(level)))
                let radius = 0.9 + 1.6 * Double(level) * (0.5 + 0.5 * twinkle)
                let rect = CGRect(x: x - CGFloat(radius), y: y - CGFloat(radius), width: CGFloat(radius * 2), height: CGFloat(radius * 2))
                let halo = rect.insetBy(dx: -CGFloat(radius) * 1.2, dy: -CGFloat(radius) * 1.2)
                fill(CGPath(ellipseIn: halo, transform: nil), glow, alpha: alpha * 0.18, in: ctx)
                fill(CGPath(ellipseIn: rect, transform: nil), glow, alpha: alpha, in: ctx)
            }
        case .vinyl:
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let radius = min(size.width, size.height) / 2 - 1.25 + avg * 0.4
            let rotation = date.timeIntervalSinceReferenceDate * 1.4
            let discColor = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1)
            let record = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
            fill(record, discColor, in: ctx)
            stroke(record, palette.tint, width: 1.25, alpha: 0.6, in: ctx)
            for groove in 0..<3 {
                let grooveRadius = radius * (0.55 + 0.13 * CGFloat(groove))
                let ring = CGPath(ellipseIn: CGRect(x: center.x - grooveRadius, y: center.y - grooveRadius, width: grooveRadius * 2, height: grooveRadius * 2), transform: nil)
                stroke(ring, .white, width: 0.75, alpha: 0.22, in: ctx)
            }
            ctx.saveGState()
            ctx.beginPath()
            ctx.addArc(center: center, radius: radius * 0.88, startAngle: CGFloat(rotation), endAngle: CGFloat(rotation + 1.1), clockwise: false)
            ctx.setStrokeColor(cgColor(.white, alpha: 0.5))
            ctx.setLineWidth(1.25)
            ctx.strokePath()
            ctx.restoreGState()
            let labelRadius = radius * 0.38
            let label = CGPath(ellipseIn: CGRect(x: center.x - labelRadius, y: center.y - labelRadius, width: labelRadius * 2, height: labelRadius * 2), transform: nil)
            fill(label, palette.tint, in: ctx)
            let marker = CGPoint(x: center.x + cos(CGFloat(rotation)) * labelRadius * 0.7, y: center.y + sin(CGFloat(rotation)) * labelRadius * 0.7)
            fill(CGPath(ellipseIn: CGRect(x: marker.x - 0.8, y: marker.y - 0.8, width: 1.6, height: 1.6), transform: nil), .white, alpha: 0.55, in: ctx)
            let holeRadius = max(1, radius * 0.09)
            fill(CGPath(ellipseIn: CGRect(x: center.x - holeRadius, y: center.y - holeRadius, width: holeRadius * 2, height: holeRadius * 2), transform: nil), discColor, in: ctx)
            let pivot = CGPoint(x: size.width - 2.5, y: 2.5)
            let needleAngle: CGFloat = -0.55
            let needleRadius = (min(size.width, size.height) / 2 - 0.25) * 0.82
            let needle = CGPoint(x: center.x + cos(needleAngle) * needleRadius, y: center.y + sin(needleAngle) * needleRadius)
            let counterweight = CGPoint(x: pivot.x + (pivot.x - needle.x) * 0.18, y: pivot.y + (pivot.y - needle.y) * 0.18)
            let arm = CGMutablePath()
            arm.move(to: counterweight)
            arm.addLine(to: pivot)
            arm.addLine(to: needle)
            stroke(arm, palette.tint, width: 1.25, in: ctx)
            fill(CGPath(ellipseIn: CGRect(x: pivot.x - 1.6, y: pivot.y - 1.6, width: 3.2, height: 3.2), transform: nil), palette.tint, in: ctx)
            fill(CGPath(ellipseIn: CGRect(x: needle.x - 0.9, y: needle.y - 0.9, width: 1.8, height: 1.8), transform: nil), .white, alpha: 0.9, in: ctx)
        case .pulsar:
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
                (0.70, 0.30), (0.76, 0.34), (0.82, 0.12), (0.88, 0.08), (0.92, 0.0),
            ]
            let energy = levels.isEmpty ? 0.5 : Double(levels.reduce(0, +)) / Double(levels.count)
            let liveGain = CGFloat(0.30 + 0.70 * pow(energy, 0.6))
            let liveContour: [(u: Double, h: Double)] = contour.map { point in
                let band = min(1, max(0, (point.u - 0.08) / 0.84))
                let level = Double(levelAt(band, levels: levels))
                return (point.u, point.h * (0.35 + 0.65 * level))
            }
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
                let path = CGMutablePath()
                for step in 0...steps {
                    let fraction = Double(step) / Double(steps)
                    let base = contourHeight(fraction - phase)
                    let ripple = sin(fraction * Double.pi * 4 + now * 2.2 - Double(row) * 0.7) * 0.08 * base
                    let disp = (base + ripple) * Double(liveGain * amplitude)
                    let point = CGPoint(x: CGFloat(fraction) * size.width, y: baseline - CGFloat(disp))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                stroke(path, palette.tint, width: lineWidth, alpha: CGFloat(0.6 + 0.4 * rowT), in: ctx)
            }
        case .helix:
            let now = date.timeIntervalSinceReferenceDate
            let midY = size.height / 2
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let twist = now * 1.2
            let steps = 48
            let strandPoint: (Double, Double) -> CGPoint = { fraction, phase in
                let level = self.levelAt(fraction, levels: levels)
                let amp = (size.height / 2 - 1) * CGFloat(0.45 + 0.55 * Double(max(level, avg * 0.6)))
                let y = midY + CGFloat(sin(fraction * Double.pi * 4 + twist + phase)) * amp
                return CGPoint(x: CGFloat(fraction) * size.width, y: y)
            }
            for strand in 0..<2 {
                let phase = Double(strand) * Double.pi
                let path = CGMutablePath()
                for step in 0...steps {
                    let point = strandPoint(Double(step) / Double(steps), phase)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                stroke(path, palette.tint, width: 1.5, in: ctx)
            }
            let travel = (twist / (Double.pi * 4)).truncatingRemainder(dividingBy: 1)
            var rung = 0
            while Double(rung) * 0.12 <= 1 {
                let shifted = Double(rung) * 0.12 - travel
                let fraction = shifted - floor(shifted)
                let a = strandPoint(fraction, 0)
                let b = strandPoint(fraction, Double.pi)
                let rungPath = CGMutablePath()
                rungPath.move(to: a)
                rungPath.addLine(to: b)
                stroke(rungPath, palette.tint, width: 1, alpha: 0.45, in: ctx)
                rung += 1
            }
        case .shell:
            let now = date.timeIntervalSinceReferenceDate
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let avg = levels.isEmpty ? 0.3 : levels.reduce(0, +) / CGFloat(levels.count)
            let beat = CGFloat(0.5 + 0.5 * cos(now * 0.55))
            let contract = (0.45 + 0.55 * beat) * CGFloat(1 + 0.05 * Double(avg))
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
                    let segment = CGMutablePath()
                    segment.move(to: pointAt(t0))
                    segment.addLine(to: pointAt(t1))
                    stroke(segment, palette.tint, width: lineWidth, alpha: CGFloat(opacity), cap: .round, in: ctx)
                }
            }
        case .orb:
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
                let color = NSColor(calibratedHue: CGFloat(hue), saturation: 0.75, brightness: 0.9, alpha: 1)
                let rect = CGRect(
                    x: center.x - geometry.radiusX, y: cy - geometry.radiusY,
                    width: geometry.radiusX * 2, height: geometry.radiusY * 2
                )
                stroke(CGPath(ellipseIn: rect, transform: nil), color, width: 0.9, in: ctx)
            }
        }
    }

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

    private func updatePeaks(_ newBands: [Float], date: Date) {
        guard !newBands.isEmpty, barCount > 0 else { return }
        if peaks.count != barCount {
            peaks = Array(repeating: 0, count: barCount)
            peakDates = Array(repeating: .distantPast, count: barCount)
        }
        for index in 0..<barCount {
            let value = level(index, date: date, bands: newBands, playing: true)
            if value >= peaks[index] {
                peaks[index] = value
                peakDates[index] = date
            }
        }
    }

    private func retroLevel(_ index: Int, base: CGFloat, date: Date) -> CGFloat {
        guard peaks.count == barCount, peakDates.count == barCount else { return base }
        let elapsed = date.timeIntervalSince(peakDates[index])
        let held = peaks[index] * max(0, 1 - max(0, elapsed - 0.08) * 1.4)
        return pow(min(1, max(base, held)), 0.7)
    }

    private func barHeight(_ level: CGFloat) -> CGFloat {
        let base = height * 0.3
        return max(2, base + (height - base) * level)
    }

    private func level(_ index: Int, date: Date, bands: [Float], playing: Bool) -> CGFloat {
        if let value = VisualizerGeometry.sample(bands, index: index, count: barCount) {
            return min(1, max(0.08, value))
        }
        guard playing else { return 0.18 }
        let phase = date.timeIntervalSinceReferenceDate
        let wave = abs(sin(phase * 2.6 + Double(index) * 1.25)) * 0.65
            + abs(sin(phase * 5.1 + Double(index) * 0.7)) * 0.35
        return CGFloat(max(0.18, min(1, 0.18 + 0.82 * wave)))
    }

    private func segmentColor(_ segment: Int, lit: Bool, isPeak: Bool) -> NSColor {
        guard lit else { return palette.labelColor.withAlphaComponent(0.15) }
        let base: NSColor = segment < 2 ? .systemGreen : (segment == 2 ? .systemYellow : .systemRed)
        return isPeak ? base : base.withAlphaComponent(0.65)
    }
}

enum MenuBarTypography {
    static func font(fontName: String, size: Int) -> NSFont {
        let pointSize = CGFloat(size)
        if fontName == "System" { return .systemFont(ofSize: pointSize) }
        return NSFont(name: fontName, size: pointSize) ?? .systemFont(ofSize: pointSize)
    }

    static func displayName(_ name: String) -> String {
        if name == "System" { return "System" }
        return NSFont(name: name, size: 13)?.displayName ?? name
    }

    static func width(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

@MainActor
final class MenuBarOverlayController {
    private let visualizerView = VisualizerOverlayView()
    private let marqueeView = MarqueeOverlayView()

    init() {
        visualizerView.isHidden = true
        marqueeView.isHidden = true
    }

    func attach(to view: NSView) {
        view.addSubview(visualizerView)
        view.addSubview(marqueeView)
    }

    func updateVisualizer(
        frame: CGRect?,
        style: VisualizerStyle,
        playing: Bool,
        tint: NSColor,
        labelColor: NSColor,
        dimmed: Bool,
        reduceMotion: Bool,
        spectrum: SpectrumDisplay,
        scale: CGFloat
    ) {
        guard let frame else {
            visualizerView.isHidden = true
            visualizerView.stop()
            return
        }
        visualizerView.isHidden = false
        if visualizerView.frame != frame { visualizerView.frame = frame }
        visualizerView.update(
            style: style,
            playing: playing,
            tint: tint,
            labelColor: labelColor,
            dimmed: dimmed,
            reduceMotion: reduceMotion,
            spectrum: spectrum,
            scale: scale
        )
    }

    func updateMarquee(
        frame: CGRect?,
        text: String?,
        font: NSFont,
        color: NSColor,
        dimmed: Bool,
        reduceMotion: Bool
    ) {
        guard let frame, let text else {
            marqueeView.isHidden = true
            marqueeView.clear()
            return
        }
        marqueeView.isHidden = false
        if marqueeView.frame != frame { marqueeView.frame = frame }
        marqueeView.update(text: text, font: font, color: color, dimmed: dimmed, reduceMotion: reduceMotion)
    }
}

@MainActor
final class VisualizerOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private let imageLayer = CALayer()
    private let painter = MenuBarVisualizerPainter()
    private var timer: Timer?
    private var playing = false
    private var reduceMotion = false
    private var scale: CGFloat = 2
    private var spectrum: SpectrumDisplay?
    private var lastActiveDate: Date?
    private var lastActiveBands: [Float] = []
    private var pausedDuration: TimeInterval = 0
    private var pauseStarted: Date?
    private var resumeGraceUntil: Date?
    private struct StaticRenderKey: Equatable {
        var style: VisualizerStyle
        var playing: Bool
        var tint: NSColor
        var labelColor: NSColor
        var dimmed: Bool
        var reduceMotion: Bool
        var scale: CGFloat
        var bounds: CGRect
    }
    private var staticRenderKey: StaticRenderKey?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(imageLayer)
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .trilinear
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
    }

    func update(
        style: VisualizerStyle,
        playing: Bool,
        tint: NSColor,
        labelColor: NSColor,
        dimmed: Bool,
        reduceMotion: Bool,
        spectrum: SpectrumDisplay,
        scale: CGFloat
    ) {
        let wasPlaying = self.playing
        painter.style = style
        painter.barCount = 5
        painter.height = 14
        painter.palette = VisualizerPalette(tint: tint, labelColor: labelColor, dimmed: dimmed)
        self.playing = playing
        self.reduceMotion = reduceMotion
        self.spectrum = spectrum
        self.scale = scale
        if wasPlaying && !playing {
            pauseStarted = Date()
        }
        if !wasPlaying && playing {
            if let pauseStarted {
                pausedDuration += Date().timeIntervalSince(pauseStarted)
                self.pauseStarted = nil
            }
            resumeGraceUntil = Date().addingTimeInterval(0.15)
        }
        if playing && !reduceMotion {
            staticRenderKey = nil
            start()
        } else {
            stop()
            let key = StaticRenderKey(
                style: style,
                playing: playing,
                tint: tint,
                labelColor: labelColor,
                dimmed: dimmed,
                reduceMotion: reduceMotion,
                scale: scale,
                bounds: bounds
            )
            guard key != staticRenderKey || imageLayer.contents == nil else { return }
            staticRenderKey = key
            if !playing, let frozen = lastActiveDate {
                renderFrame(date: frozen, bands: lastActiveBands, playingOverride: true)
            } else {
                renderFrame()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderFrame() }
        }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        timer = t
        renderFrame()
    }

    private func renderFrame(date: Date? = nil, bands: [Float]? = nil, playingOverride: Bool? = nil) {
        let renderPlaying = playingOverride ?? playing
        let renderDate = date ?? Date().addingTimeInterval(-pausedDuration)
        let liveBands = spectrum.map { $0.isRunning ? $0.bands : [] } ?? []
        let inResumeGrace = resumeGraceUntil.map { Date() < $0 } ?? false
        let currentBands = bands ?? (
            renderPlaying && inResumeGrace && liveBands.allSatisfy({ $0 == 0 }) && !lastActiveBands.isEmpty
                ? lastActiveBands : liveBands
        )
        guard let image = painter.snapshot(levels: currentBands, playing: renderPlaying, date: renderDate, scale: scale) else { return }
        if renderPlaying {
            lastActiveDate = renderDate
            lastActiveBands = currentBands
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        imageLayer.contents = image
        CATransaction.commit()
    }
}

@MainActor
final class MarqueeOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private let staticTextLayer = CATextLayer()
    private let clipLayer = CALayer()
    private var textLayers: [CATextLayer] = []
    private var signature = ""
    private var staticLineHeight: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        staticTextLayer.isHidden = true
        staticTextLayer.isWrapped = false
        staticTextLayer.truncationMode = .end
        staticTextLayer.alignmentMode = .left
        layer?.addSublayer(staticTextLayer)
        clipLayer.masksToBounds = true
        layer?.addSublayer(clipLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        clipLayer.frame = bounds
        guard !staticTextLayer.isHidden else { return }
        staticTextLayer.frame = NSRect(x: 0, y: (bounds.height - staticLineHeight) / 2, width: bounds.width, height: staticLineHeight)
        staticTextLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    func clear() {
        signature = ""
        staticTextLayer.isHidden = true
        staticTextLayer.string = nil
        clipLayer.isHidden = true
        removeTextLayers()
    }

    func update(text: String, font: NSFont, color: NSColor, dimmed: Bool, reduceMotion: Bool) {
        guard bounds.width > 0 else { return }
        let alpha = color.alphaComponent * (dimmed ? 0.45 : 1)
        let displayColor = color.withAlphaComponent(alpha)
        let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let needsScroll = measured > bounds.width && !reduceMotion
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let colorKey = String(format: "%.3f,%.3f,%.3f", srgb.redComponent, srgb.greenComponent, srgb.blueComponent)
        let newSignature = [
            text, String(Int(bounds.width.rounded())), font.fontName, String(Int(font.pointSize)),
            String(Int(alpha * 100)), colorKey, needsScroll ? "scroll" : "static"
        ].joined(separator: "|")
        if newSignature == signature { return }
        signature = newSignature
        if needsScroll {
            staticTextLayer.isHidden = true
            buildScrolling(text: text, font: font, color: displayColor, width: measured)
        } else {
            clipLayer.isHidden = true
            removeTextLayers()
            staticLineHeight = ceil(font.ascender - font.descender + 2)
            staticTextLayer.isHidden = false
            staticTextLayer.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: displayColor])
            staticTextLayer.frame = NSRect(x: 0, y: (bounds.height - staticLineHeight) / 2, width: bounds.width, height: staticLineHeight)
            staticTextLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        }
    }

    private func removeTextLayers() {
        for layer in textLayers { layer.removeFromSuperlayer() }
        textLayers = []
    }

    private func buildScrolling(text: String, font: NSFont, color: NSColor, width: CGFloat) {
        removeTextLayers()
        clipLayer.isHidden = false
        clipLayer.frame = bounds
        let lineHeight = ceil(font.ascender - font.descender + 2)
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let travel = width + 40
        let duration = TimeInterval(max(width, 1) / 40)
        for copy in 0..<2 {
            let textLayer = CATextLayer()
            textLayer.contentsScale = scale
            textLayer.string = attributed
            textLayer.isWrapped = false
            textLayer.alignmentMode = .left
            textLayer.frame = CGRect(
                x: copy == 0 ? 0 : travel,
                y: (bounds.height - lineHeight) / 2,
                width: width + 2,
                height: lineHeight
            )
            clipLayer.addSublayer(textLayer)
            textLayers.append(textLayer)
            let animation = CABasicAnimation(keyPath: "transform.translation.x")
            animation.fromValue = 0
            animation.toValue = -travel
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.beginTime = CACurrentMediaTime() + 0.7
            animation.fillMode = .backwards
            textLayer.add(animation, forKey: "marquee")
        }
    }
}
