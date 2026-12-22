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
        let interval = 1.0 / max(1, framesPerSecond)
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        date = Date()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.date = Date() }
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
            .onChange(of: framesPerSecond) { _, _ in syncClock() }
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

extension VisualizerPalette {
    static func resolving(_ tint: Color, appearance: NSAppearance, dimmed: Bool = false) -> VisualizerPalette {
        var palette = VisualizerPalette(dimmed: dimmed)
        appearance.performAsCurrentDrawingAppearance {
            palette.tint = NSColor(tint).usingColorSpace(.sRGB) ?? .labelColor
            palette.labelColor = NSColor.labelColor.usingColorSpace(.sRGB) ?? .labelColor
        }
        return palette
    }
}

final class PopoverVisualizerCache {
    struct Key: Equatable {
        var style: VisualizerStyle
        var barCount: Int
        var height: CGFloat
        var tint: NSColor
        var labelColor: NSColor
        var scale: CGFloat
    }
    var image: CGImage?
    var key: Key?
    var date = Date()
    var bands: [Float] = []
    var wasPlaying = false
    var pausedAt: Date?
    var pausedDuration: TimeInterval = 0
    var resumeGraceUntil: Date?
}

/// One visualizer, twelve styles. Live spectrum bands when the tap runs,
/// synthesized motion otherwise.
///
/// Rendered by the shared CGContext painter into one image per frame.
/// The timer is not created when playback stops, so an idle menu bar
/// item costs no wakeups for a static frame.
struct PopoverVisualizerView: View {
    var style: VisualizerStyle
    var playing: Bool
    var barCount: Int = 5
    var height: CGFloat = 14
    var tint: Color = .primary
    var framesPerSecond: Double = 30
    var cache: PopoverVisualizerCache

    @EnvironmentObject private var spectrum: SpectrumDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var painter = MenuBarVisualizerPainter()

    private var canvasWidth: CGFloat { VisualizerGeometry.canvasWidth(style: style, barCount: barCount, height: height) }

    private var animating: Bool {
        playing && !reduceMotion
    }

    var body: some View {
        VisualizerTickView(active: animating, framesPerSecond: framesPerSecond) { date in
            frameImage(date: date)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func frameImage(date: Date) -> some View {
        if let image = snapshot(date: date) {
            Image(decorative: image, scale: displayScale)
                .resizable()
                .interpolation(.high)
                .frame(width: canvasWidth, height: height)
        } else {
            Color.clear.frame(width: canvasWidth, height: height)
        }
    }

    private func snapshot(date rawDate: Date) -> CGImage? {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
        let palette = VisualizerPalette.resolving(tint, appearance: appearance)
        painter.style = style
        painter.barCount = barCount
        painter.height = height
        painter.palette = palette
        let key = PopoverVisualizerCache.Key(
            style: style,
            barCount: barCount,
            height: height,
            tint: palette.tint,
            labelColor: palette.labelColor,
            scale: displayScale
        )
        let now = Date()
        if !playing {
            if cache.wasPlaying {
                cache.wasPlaying = false
                cache.pausedAt = now
            }
            if let image = cache.image, let cachedKey = cache.key {
                guard cachedKey != key else { return image }
                let updated = painter.snapshot(levels: cache.bands, playing: true, date: cache.date, scale: displayScale)
                cache.image = updated
                cache.key = key
                return updated
            }
            return painter.snapshot(levels: [], playing: false, date: rawDate, scale: displayScale)
        }
        if !cache.wasPlaying {
            cache.wasPlaying = true
            if let pausedAt = cache.pausedAt {
                cache.pausedDuration += now.timeIntervalSince(pausedAt)
                cache.pausedAt = nil
            }
            cache.resumeGraceUntil = now.addingTimeInterval(0.15)
        }
        let liveBands = spectrum.isRunning ? spectrum.bands : []
        let inResumeGrace = cache.resumeGraceUntil.map { now < $0 } ?? false
        let bands = inResumeGrace && liveBands.allSatisfy({ $0 == 0 }) && !cache.bands.isEmpty ? cache.bands : liveBands
        let renderDate = rawDate.addingTimeInterval(-cache.pausedDuration)
        guard let image = painter.snapshot(levels: bands, playing: true, date: renderDate, scale: displayScale) else { return nil }
        cache.image = image
        cache.key = key
        cache.date = renderDate
        cache.bands = bands
        return image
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

struct StatusItemContentView: View {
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
