import AppKit
import SwiftUI

/// Owns the status item, its SwiftUI hosting view, menu bar overlays and
/// AppKit hit-testing for the transport buttons.
@MainActor
final class StatusItemController {
    private let coordinator: Coordinator
    private let settings: AppSettings
    private let analyzer: SpectrumAnalyzer
    private let menuBarOverlays = MenuBarOverlayController()
    private var statusItem: NSStatusItem!
    private var hostingView: NSView?
    private var controlFrames: [String: CGRect] = [:]
    private var lastWheelVolumeDate = Date.distantPast

    var popoverIsShown: () -> Bool = { false }
    var closePopover: () -> Void = {}
    var togglePopover: () -> Void = {}
    var onCancelResignClose: () -> Void = {}
    var onHideStatusItem: () -> Void = {}
    var onStatusItemReady: ((NSStatusItem, NSView) -> Void)?

    init(coordinator: Coordinator, settings: AppSettings, analyzer: SpectrumAnalyzer) {
        self.coordinator = coordinator
        self.settings = settings
        self.analyzer = analyzer
    }

    func setup(menu: NSMenu, menuDelegate: NSMenuDelegate) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Thaw and other menu bar managers tell items apart by this name.
        statusItem.autosaveName = "com.zm.menubarplayer.main"
        guard let button = statusItem.button else { return }
        button.setAccessibilityIdentifier("com.zm.menubarplayer.main")
        button.setAccessibilityLabel("MenuBarPlayer")
        button.image = NSImage()

        let view = StatusItemContentView(
            onControlFrames: { [weak self] frames in
                Task { @MainActor in
                    self?.controlFrames = frames
                    self?.updateMenuBarOverlays()
                }
            },
            onDimmedChange: { [weak self] in
                Task { @MainActor in self?.invalidateStatusItem() }
            }
        )
            .environmentObject(coordinator)
            .environmentObject(settings)
            .environmentObject(analyzer.display)
        let hosting = StatusHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 140, height: 22)
        hosting.onMouseDown = { [weak self, weak hosting] event in
            guard let self, let hosting, let window = hosting.window else { return }
            // locationInWindow is bogus inside the menu bar window (stuck at
            // its center); convert the screen mouse location instead.
            let windowPoint = window.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
            let point = hosting.convert(windowPoint, from: nil)
            let height = hosting.bounds.height
            let wasShown = MainActor.assumeIsolated { () -> Bool in
                self.onCancelResignClose()
                return self.popoverIsShown()
            }
            Task { @MainActor in self.handleStatusMouseDown(point: point, height: height, popoverWasShown: wasShown) }
        }
        hosting.onScrollWheel = { [weak self] event in self?.handleStatusScrollWheel(event) }
        hosting.menu = menu
        menu.delegate = menuDelegate
        button.addSubview(hosting)
        hostingView = hosting
        hosting.onAppearanceChange = { [weak self] in
            Task { @MainActor in self?.updateMenuBarOverlays() }
        }
        menuBarOverlays.attach(to: button)
        onStatusItemReady?(statusItem, hosting)
        statusItem.isVisible = true
    }

    func refreshWidth() {
        guard let hostingView, let button = statusItem?.button else { return }
        let barHeight = button.bounds.height > 0 ? button.bounds.height : 22
        let width = max(hostingView.fittingSize.width, 28)
        hostingView.frame = NSRect(x: 0, y: (barHeight - 22) / 2, width: width, height: 22)
        statusItem.length = width
        updateMenuBarOverlays()
    }

    private func menuBarNSFont() -> NSFont {
        MenuBarTypography.font(fontName: settings.menuBarFontName, size: settings.menuBarFontSize)
    }

    private func statusRectToButton(_ rect: CGRect, hostingFrame: CGRect) -> CGRect {
        CGRect(
            x: hostingFrame.minX + rect.minX,
            y: hostingFrame.minY + (hostingFrame.height - rect.maxY),
            width: rect.width,
            height: rect.height
        )
    }

    func updateMenuBarOverlays() {
        guard let button = statusItem?.button, let hostingView else { return }
        let hostFrame = hostingView.frame
        let canShow = statusItem.isVisible
        let playing = coordinator.state.isPlaying
        let paused = !playing
        let appIconPaused = settings.pausedMenuBarDisplay == .appIcon && paused
        let dimmed = settings.pausedMenuBarDisplay == .dim && paused
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var tint = NSColor.labelColor
        var label = NSColor.labelColor
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            label = NSColor.labelColor.usingColorSpace(.sRGB) ?? .white
            tint = NSColor(settings.menuBarTintColor).usingColorSpace(.sRGB) ?? label
        }
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        var visualizerFrame: CGRect?
        if canShow, !appIconPaused, settings.menuBarVisualizer, let rect = controlFrames["visualizer"] {
            visualizerFrame = statusRectToButton(rect, hostingFrame: hostFrame)
        }
        menuBarOverlays.updateVisualizer(
            frame: visualizerFrame,
            style: settings.menuBarVisualizerStyle,
            playing: playing,
            tint: tint,
            labelColor: label,
            dimmed: dimmed,
            reduceMotion: reduceMotion,
            spectrum: analyzer.display,
            scale: scale
        )

        var titleFrame: CGRect?
        var titleText: String?
        if canShow, !appIconPaused, settings.showTitle, settings.marquee,
           let track = coordinator.state.track, let rect = controlFrames["title"] {
            let text = track.menuBarText(
                songTitle: settings.showSongTitle,
                artist: settings.showArtist,
                album: settings.showAlbum
            )
            if !text.isEmpty {
                titleFrame = statusRectToButton(rect, hostingFrame: hostFrame)
                titleText = text
            }
        }
        menuBarOverlays.updateMarquee(
            frame: titleFrame,
            text: titleText,
            font: menuBarNSFont(),
            color: label,
            dimmed: dimmed,
            reduceMotion: reduceMotion
        )
    }

    private func handleStatusScrollWheel(_ event: NSEvent) {
        guard settings.scrollWheelVolume, coordinator.activeSource != nil else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
        guard delta != 0, Date().timeIntervalSince(lastWheelVolumeDate) > 0.08 else { return }
        lastWheelVolumeDate = Date()
        guard let current = SystemVolume.current else { return }
        let step: Double = delta > 0 ? 0.04 : -0.04
        SystemVolume.set(min(1, max(0, current + step)))
    }

    private func handleStatusMouseDown(point: NSPoint, height: CGFloat, popoverWasShown: Bool = false) {
        let swiftPoint = NSPoint(x: point.x, y: height - point.y)
        if coordinator.activeSource != nil {
            if controlFrames["play"]?.contains(swiftPoint) == true {
                if coordinator.canSend(.playPause) { coordinator.send(.playPause) }
                return
            }
            if controlFrames["prev"]?.contains(swiftPoint) == true {
                if coordinator.canSend(.previous) { coordinator.send(.previous) }
                return
            }
            if controlFrames["next"]?.contains(swiftPoint) == true {
                if coordinator.canSend(.next) { coordinator.send(.next) }
                return
            }
        }
        switch settings.statusClickAction {
        case .popover:
            if popoverWasShown {
                closePopover()
            } else {
                togglePopover()
            }
        case .playPause:
            if coordinator.activeSource != nil {
                coordinator.send(.playPause)
            } else if popoverWasShown {
                closePopover()
            } else {
                togglePopover()
            }
        case .openApp:
            if coordinator.activeSource != nil {
                coordinator.openActiveSourceApp()
            } else if popoverWasShown {
                closePopover()
            } else {
                togglePopover()
            }
        }
    }

    func updateVisibility() {
        guard let statusItem else { return }
        let shouldHide = !settings.showMenuBarItem || (settings.autoHide && !coordinator.state.hasSession) || (settings.pausedMenuBarDisplay == .hide && !coordinator.state.isPlaying)
        if shouldHide && statusItem.isVisible {
            closePopover()
            statusItem.isVisible = false
            onHideStatusItem()
        } else if !shouldHide && !statusItem.isVisible {
            statusItem.isVisible = true
            refreshWidth()
        }
        updateMenuBarOverlays()
    }

    private func invalidateStatusItem() {
        guard let button = statusItem?.button else { return }
        // Opacity/grayscale only touch SwiftUI layers; invalidate after the
        // view renders so the menu bar replicant matches the dimmed state.
        button.needsDisplay = true
        button.subviews.forEach { $0.needsDisplay = true }
    }

    func updateSpectrumGate() {
        let menuBarVisible = statusItem?.isVisible == true
        let popoverVisible = popoverIsShown()
        if settings.seekBarStyle == .flat || !popoverVisible {
            analyzer.cancelPrecompute()
        }
        let visualsVisible = (settings.menuBarVisualizer && menuBarVisible)
            || (settings.popoverVisualizer && popoverVisible)
        let waveformVisible = settings.seekBarStyle != .flat && popoverVisible
        let shouldRun = coordinator.state.isPlaying && (visualsVisible || waveformVisible)
        if shouldRun && !analyzer.isRunning {
            analyzer.start()
        } else if !shouldRun && analyzer.isRunning {
            analyzer.stop()
        }
    }
}
