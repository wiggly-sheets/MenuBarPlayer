import AppKit
import UserNotifications
import CoreAudio
import Combine
import SwiftUI

/// Hosting view that intercepts mouseDown so AppKit can hit-test the
/// transport buttons: SwiftUI buttons inside a status item hosting view do
/// not reliably receive clicks.


final class StatusHostingView<Content: View>: NSHostingView<Content> {
    var onMouseDown: ((NSEvent) -> Void)?
    var onScrollWheel: ((NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
    }
    override func scrollWheel(with event: NSEvent) {
        onScrollWheel?(event)
    }
}

@MainActor
final class HoverTrackingOwner: NSObject {
    var onEntered: (() -> Void)?
    var onExited: (() -> Void)?
    @objc func mouseEntered(_ event: NSEvent) { onEntered?() }
    @objc func mouseExited(_ event: NSEvent) { onExited?() }
}

/// Container for the popover hosting view; intercepts every mouse event so
/// AppKit can hit-test popover controls (SwiftUI ones never fire there).
final class PopoverContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, hit !== self else { return hit }
        if let hostingView, hit === hostingView || hit.isDescendant(of: hostingView) {
            return self
        }
        return hit
    }

    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    weak var hostingView: NSView?
    var trackDragLoop = false

    override var fittingSize: NSSize { hostingView?.fittingSize ?? super.fittingSize }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
        guard trackDragLoop, let window else { return }
        var iterations = 0
        while iterations < 600, window.isVisible {
            iterations += 1
            let ev = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true)
                ?? window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.05), inMode: .eventTracking, dequeue: true)
            guard let ev else { continue }
            if ev.type == .leftMouseUp {
                onMouseUp?(ev)
                break
            }
            onMouseDragged?(ev)
        }
        trackDragLoop = false
    }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }
}

/// Owns the status item, popover and settings window, and wires the playback
/// sources into the coordinator.
@MainActor final class PopoverDragState: ObservableObject {
    @Published var volume: Double?
    /// Last dropped volume, authoritative until the poll confirms the
    /// system volume matches it (or the hold expires).
    @Published var settledVolume: Double?
    @Published var seek: Double?
    /// Dropped seek target, displayed until the source position
    /// confirms it (or the hold expires) so the thumb does not
    /// bounce back to the old position while waiting.
    @Published var seekHold: Double?
    var seekHoldUntil = Date.distantPast
    var preMute: Double?
    var volumeHoldUntil = Date.distantPast
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let coordinator = Coordinator()
    let settings = AppSettings()
    let analyzer = SpectrumAnalyzer()

    private var statusItem: NSStatusItem!
    private var hostingView: NSView?
    private let menuBarOverlays = MenuBarOverlayController()
    private var overlayObservers: [NSObjectProtocol] = []
    private var missionControlTimer: Timer?
    private var overlayHiddenForMissionControl = false
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var currentMPDConfig = ""
    private var currentMPVConfig = ""
    private var currentVLCConfig = ""
    private var currentJellyfinConfig = ""
    private var currentPlexampConfig = ""
    private var currentIINAConfig = ""
    private var currentKodiConfig = ""
    private var currentJRiverConfig = ""
    private var currentFoobarConfig = ""
    private var currentLyrionConfig = ""
    private var currentEmbyConfig = ""
    private var keyMonitor: Any?
    private var controlFrames: [String: CGRect] = [:]
    private var popoverFrames: [String: CGRect] = [:]
    private weak var popoverContainer: PopoverContainerView?
    private enum PopoverDrag { case volume(CGRect); case seek(CGRect, Double) }
    private var activePopoverDrag: PopoverDrag?
    private var pendingSeek: Double?
    private let dragState = PopoverDragState()
    private weak var popoverTintView: NSView?
    private weak var popoverGlassView: NSGlassEffectView?
    private let popoverHotKey = PopoverHotKey()
    private var hoverOwner: HoverTrackingOwner?
    private var hoverPanel: NSPanel?
    private var hoverLabel: NSTextField?
    private var hoverText = ""
    private var hoverShowWork: DispatchWorkItem?
    private var anchorWindow: NSWindow?
    private var popoverCloseObserver: Any?
    private var outsideClickMonitors: [Any] = []
    private var sleepTimer: Timer?
    private var sleepEndOfTrackArmed = false
    private var sleepMinutesSelected = 0
    private var lastTrackIdentity: String?
    private var lastNotifiedIdentity: String?
    private var lastTintURL: URL?
    private var tintComputed = false
    private var lastVizArtURL: URL?
    private var vizArtComputed = false
    private var lastPresentedTrack: Track?
    private var lastPresentedPlaying: Bool?
    private var lastPresentedHasSession: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        applyPopoverHotKey()
        applyTransportHotKeys()
        popoverCloseObserver = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hideAnchorWindow()
                self?.removeOutsideClickMonitors()
                self?.settings.popoverQueuePage = false
                self?.popover?.contentViewController = nil
                self?.updateSpectrumGate()
            }
        }
        reconcileSources()
        observeState()
        observeSettings()
        coordinator.setPreferredSource(settings.preferredSourceID)
        coordinator.sourcePriority = settings.sourcePriority
        coordinator.sourcePriorityEnabled = settings.sourcePriorityEnabled

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
                if event.charactersIgnoringModifiers == "," {
                    Task { @MainActor in self.openSettings() }
                    return nil
                }
                if event.charactersIgnoringModifiers == "q" {
                    Task { @MainActor in NSApp.terminate(nil) }
                    return nil
                }
            }
            return event
        }


        DispatchQueue.main.async { [weak self] in
            Task { @MainActor in self?.refreshWidth() }
        }
        updateVisibility()
    }

    func applicationWillTerminate(_ notification: Notification) {
        for id in SourceID.allCases { coordinator.detach(id) }
        missionControlTimer?.invalidate()
        analyzer.stop()
        sleepTimer?.invalidate()
        popoverHotKey.shutdown()
        if let popoverCloseObserver {
            NotificationCenter.default.removeObserver(popoverCloseObserver)
            self.popoverCloseObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        removeOutsideClickMonitors()
        for observer in overlayObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        overlayObservers = []
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Thaw and other menu bar managers tell items apart by this name.
        statusItem.autosaveName = "com.zm.menubarplayer.main"
        guard let button = statusItem.button else { return }
        button.setAccessibilityIdentifier("com.zm.menubarplayer.main")
        button.setAccessibilityLabel("MenuBarPlayer")
        button.image = NSImage()

        let view = MenuBarView(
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
            guard let hosting, let window = hosting.window else { return }
            // locationInWindow is bogus inside the menu bar window (stuck at
            // its center); convert the screen mouse location instead.
            let windowPoint = window.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
            let point = hosting.convert(windowPoint, from: nil)
            let height = hosting.bounds.height
            Task { @MainActor in self?.handleStatusMouseDown(point: point, height: height) }
        }
        hosting.onScrollWheel = { [weak self] event in self?.handleStatusScrollWheel(event) }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit MenuBarPlayer", action: #selector(menuQuitApp), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        hosting.menu = menu
        menu.delegate = self
        button.addSubview(hosting)
        hostingView = hosting
        menuBarOverlays.onAppearanceChange = { [weak self] in
            Task { @MainActor in self?.updateMenuBarOverlays() }
        }
        menuBarOverlays.host.menu = hosting.menu
        menuBarOverlays.host.onMouseDown = { [weak self, weak hosting] in
            guard let hosting, let window = hosting.window else { return }
            let windowPoint = window.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
            let point = hosting.convert(windowPoint, from: nil)
            let height = hosting.bounds.height
            Task { @MainActor in self?.handleStatusMouseDown(point: point, height: height) }
        }
        menuBarOverlays.host.onScrollWheel = { [weak self] event in
            self?.handleStatusScrollWheel(event)
        }
        menuBarOverlays.host.onMouseEntered = { [weak self] in self?.scheduleHoverPanel() }
        menuBarOverlays.host.onMouseExited = { [weak self] in self?.hideHoverPanel() }
        DispatchQueue.main.async { [weak self] in
            Task { @MainActor in self?.observeOverlayWindow() }
        }
        let owner = HoverTrackingOwner()
        owner.onEntered = { [weak self] in self?.scheduleHoverPanel() }
        owner.onExited = { [weak self] in self?.hideHoverPanel() }
        hoverOwner = owner
        hosting.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: owner,
            userInfo: nil
        ))
        statusItem.isVisible = true
    }

    private func observeOverlayWindow() {
        for observer in overlayObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        overlayObservers = []
        let center = NotificationCenter.default
        if let window = statusItem?.button?.window {
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                overlayObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.updateMenuBarOverlays() }
                })
            }
        }
        overlayObservers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateMenuBarOverlays() }
        })
    }

    private func refreshWidth() {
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

    private func updateMenuBarOverlays() {
        guard let button = statusItem?.button, let hostingView else { return }
        let hostFrame = hostingView.frame
        let visible = statusItem.isVisible
        let windowFrame: CGRect? = visible
            ? button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) }
            : nil
        if let windowFrame {
            menuBarOverlays.updateHostFrame(CGRect(origin: .zero, size: windowFrame.size))
        }
        let canShow = windowFrame != nil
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
        let titleSlotAvailable = canShow && !appIconPaused && settings.showTitle && settings.marquee
            && coordinator.state.track != nil && controlFrames["title"] != nil
        updateMissionControlPoll(needsPoll: visualizerFrame != nil || titleSlotAvailable)
        if overlayHiddenForMissionControl {
            visualizerFrame = nil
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
        if titleSlotAvailable, !overlayHiddenForMissionControl,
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
        menuBarOverlays.present(frame: (visualizerFrame != nil || titleFrame != nil) ? windowFrame : nil)
    }

    private func updateMissionControlPoll(needsPoll: Bool) {
        if needsPoll, missionControlTimer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pollMissionControl() }
            }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            missionControlTimer = timer
        } else if !needsPoll, let missionControlTimer {
            missionControlTimer.invalidate()
            self.missionControlTimer = nil
            if overlayHiddenForMissionControl {
                overlayHiddenForMissionControl = false
            }
        }
    }

    private func pollMissionControl() {
        let active = MissionControlGuard.isActive()
        guard active != overlayHiddenForMissionControl else { return }
        overlayHiddenForMissionControl = active
        updateMenuBarOverlays()
        updateSpectrumGate()
    }

    private func togglePopover() {
        let popover = getPopover()
        // Fresh content + refit at every show: artwork and error lines
        // change the height, and a reused hosting controller stops
        // hit-testing after the first dismissal.
        popover.contentViewController = makePopoverContent()
        popover.contentSize = popover.contentViewController!.view.fittingSize
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        refreshWidth()
        hideHoverPanel()
        NSApp.activate(ignoringOtherApps: true)
        if statusItem.isVisible, let button = statusItem.button {
            hideAnchorWindow()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        } else {
            // No status item to anchor to (hidden in Settings): anchor to an
            // invisible 24pt window pinned to the top-right of the main
            // screen, so the popover lands where the item would have been.
            let anchor = anchorView()
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
        installOutsideClickMonitors()
        updateSpectrumGate()
        // The popover window only exists after show; taking key focus on
        // the next runloop turn stops the first click being spent on
        // activating the window instead of reaching the controls.
        DispatchQueue.main.async { [weak self] in
            self?.popover?.contentViewController?.view.window?.makeKey()
        }
    }

    private func anchorView() -> NSView {
        if let anchorWindow {
            positionAnchorWindow(anchorWindow)
            anchorWindow.orderFrontRegardless()
            if let view = anchorWindow.contentView { return view }
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = .statusBar
        window.contentView = NSView()
        positionAnchorWindow(window)
        window.orderFrontRegardless()
        anchorWindow = window
        return window.contentView!
    }

    private func positionAnchorWindow(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let frame = screen.frame
        window.setFrame(
            NSRect(x: frame.maxX - 30, y: frame.maxY - 26, width: 24, height: 24),
            display: true
        )
    }

    private func hideAnchorWindow() {
        anchorWindow?.orderOut(nil)
    }

    private func applyPopoverHotKey() {
        guard settings.hotKeyKeyCode >= 0 else {
            popoverHotKey.unregister(id: 1)
            settings.hotKeyError = nil
            return
        }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(settings.hotKeyModifiers))
        let ok = popoverHotKey.register(
            id: 1,
            keyCode: UInt32(settings.hotKeyKeyCode),
            carbonModifiers: PopoverHotKey.carbonModifiers(from: flags)
        ) { [weak self] in
            Task { @MainActor in self?.togglePopover() }
        }
        settings.hotKeyError = ok ? nil : "That shortcut could not be registered — it may already be in use by another app."
    }

    private func applyTransportHotKeys() {
        var failed = false
        func apply(id: UInt32, keyCode: Int, modifiers: Int, command: PlaybackCommand) -> Bool {
            guard keyCode >= 0 else {
                popoverHotKey.unregister(id: id)
                return true
            }
            let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
            return popoverHotKey.register(id: id, keyCode: UInt32(keyCode), carbonModifiers: PopoverHotKey.carbonModifiers(from: flags)) { [weak self] in
                Task { @MainActor in self?.coordinator.send(command) }
            }
        }
        if !apply(id: 2, keyCode: settings.playPauseHotKeyKeyCode, modifiers: settings.playPauseHotKeyModifiers, command: .playPause) { failed = true }
        if !apply(id: 3, keyCode: settings.nextHotKeyKeyCode, modifiers: settings.nextHotKeyModifiers, command: .next) { failed = true }
        if !apply(id: 4, keyCode: settings.previousHotKeyKeyCode, modifiers: settings.previousHotKeyModifiers, command: .previous) { failed = true }
        settings.transportHotKeyError = failed ? "A transport shortcut could not be registered — it may already be in use by another app." : nil
    }

    /// Transport buttons are hit-tested in AppKit because SwiftUI buttons
    /// inside the status item hosting view never receive the click.
    private var lastWheelVolumeDate = Date.distantPast

    private func handleStatusScrollWheel(_ event: NSEvent) {
        guard settings.scrollWheelVolume, coordinator.activeSource != nil else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
        guard delta != 0, Date().timeIntervalSince(lastWheelVolumeDate) > 0.08 else { return }
        lastWheelVolumeDate = Date()
        guard let current = SystemVolume.current else { return }
        let step: Double = delta > 0 ? 0.04 : -0.04
        SystemVolume.set(min(1, max(0, current + step)))
    }

    private func handleStatusMouseDown(point: NSPoint, height: CGFloat) {
        let swiftPoint = NSPoint(x: point.x, y: height - point.y)
        if coordinator.activeSource != nil {
            if controlFrames["play"]?.contains(swiftPoint) == true {
                coordinator.send(.playPause)
                return
            }
            if controlFrames["prev"]?.contains(swiftPoint) == true {
                coordinator.send(.previous)
                return
            }
            if controlFrames["next"]?.contains(swiftPoint) == true {
                coordinator.send(.next)
                return
            }
        }
        switch settings.statusClickAction {
        case .popover:
            togglePopover()
        case .playPause:
            if coordinator.activeSource != nil {
                coordinator.send(.playPause)
            } else {
                togglePopover()
            }
        case .openApp:
            if coordinator.activeSource != nil {
                coordinator.openActiveSourceApp()
            } else {
                togglePopover()
            }
        }
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuitApp() {
        NSApp.terminate(nil)
    }

    /// Fresh container + hosting view per show: SwiftUI controls inside the
    /// popover never receive clicks (same failure as the status item), so
    /// AppKit hit-tests frames reported via PreferenceKey.
    private func makePopoverContent() -> NSViewController {
        let view = PopoverView(
            onOpenSettings: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    self.popover?.performClose(nil)
                    self.openSettings()
                }
            },
            onQuit: { NSApp.terminate(nil) },
            onToggleMute: { [weak self] in self?.toggleMute() },
            onControlFrames: { [weak self] frames in
                Task { @MainActor in
                    guard let self else { return }
                    self.popoverFrames = frames
                    if let rootFrame = frames["popRootFrame"],
                       let container = self.popoverContainer,
                       abs(container.bounds.height - rootFrame.height) > 0.5 {
                        container.frame.size.height = rootFrame.height
                        self.popover?.contentSize = NSSize(width: 360, height: rootFrame.height)
                    }
                }
            }
        )
        .environmentObject(coordinator)
        .environmentObject(settings)
        .environmentObject(analyzer)
        .environmentObject(analyzer.display)
        .environmentObject(dragState)
        let hosting = NSHostingView(rootView: view)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let container = PopoverContainerView()
        container.hostingView = hosting
        container.frame = NSRect(x: 0, y: 0, width: 360, height: hosting.fittingSize.height)
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        container.onMouseDown = { [weak self, weak container] event in
            guard let container, let self else { return }
            if let (point, height) = self.popoverPoint(from: event, in: container) {
                let handle = {
                    self.handlePopoverMouseDown(point: point, height: height, event: event)
                    container.trackDragLoop = self.activePopoverDrag != nil
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { handle() }
                } else {
                    Task { @MainActor in handle() }
                }
            }
        }
        container.onMouseDragged = { [weak self, weak container] event in
            guard let container, let self else { return }
            if let (point, height) = self.popoverPoint(from: event, in: container) {
                let handle = { self.handlePopoverMouseDragged(point: point, height: height) }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { handle() }
                } else {
                    Task { @MainActor in handle() }
                }
            }
        }
        container.onMouseUp = { [weak self, weak container] event in
            guard let container, let self else { return }
            if let (point, height) = self.popoverPoint(from: event, in: container) {
                let handle = { self.handlePopoverMouseUp(point: point, height: height) }
                if Thread.isMainThread {
                    MainActor.assumeIsolated { handle() }
                } else {
                    Task { @MainActor in handle() }
                }
            }
        }
        popoverContainer = container
        switch settings.popoverMaterial {
        case .glass:
            let glass = NSGlassEffectView()
            glass.frame = container.bounds
            glass.autoresizingMask = [.width, .height]
            container.addSubview(glass, positioned: .below, relativeTo: hosting)
            popoverGlassView = glass
        case .translucent:
            let backing = NSVisualEffectView()
            backing.material = .popover
            backing.blendingMode = .behindWindow
            backing.state = .active
            backing.frame = container.bounds
            backing.autoresizingMask = [.width, .height]
            container.addSubview(backing, positioned: .below, relativeTo: hosting)
        case .solid:
            let backing = NSView()
            backing.wantsLayer = true
            backing.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            backing.frame = container.bounds
            backing.autoresizingMask = [.width, .height]
            container.addSubview(backing, positioned: .below, relativeTo: hosting)
        }
        let tint = NSView()
        tint.wantsLayer = true
        tint.frame = container.bounds
        tint.autoresizingMask = [.width, .height]
        tint.isHidden = true
        container.addSubview(tint, positioned: .below, relativeTo: hosting)
        popoverTintView = tint
        lastTintURL = nil
        tintComputed = false
        lastVizArtURL = nil
        vizArtComputed = false
        updatePopoverTint()
        updateVisualizerArtworkTint()
        let controller = NSViewController()
        controller.view = container
        return controller
    }

    private func popoverPoint(from event: NSEvent, in container: NSView) -> (NSPoint, CGFloat)? {
        guard let window = container.window else { return nil }
        let windowPoint = window.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        return (container.convert(windowPoint, from: nil), container.bounds.height)
    }

    private func sliderFraction(_ point: NSPoint, frame: CGRect) -> Double {
        guard frame.width > 0 else { return 0 }
        return min(1, max(0, Double((point.x - frame.minX) / frame.width)))
    }

    private func handlePopoverMouseDown(point: NSPoint, height: CGFloat, event: NSEvent) {
        let p = NSPoint(x: point.x, y: (popoverFrames["popRootFrame"]?.height ?? height) - point.y)
        dragState.volume = nil
        dragState.seek = nil
        let frames = popoverFrames
        if frames["popQueueBack"]?.contains(p) == true {
            settings.popoverQueuePage = false
            return
        }
        for (name, frame) in frames where name.hasPrefix("queue-") && frame.contains(p) {
            if let pos = Int(name.dropFirst(6)) {
                coordinator.send(.playAtPosition(pos))
                settings.popoverQueuePage = false
                return
            }
        }
        let hasSource = coordinator.activeSource != nil
        if hasSource {
            for (name, frame) in frames where name.hasPrefix("ctl-") && frame.contains(p) {
                switch String(name.dropFirst(4)) {
                case "playPause": coordinator.send(.playPause)
                case "previous": coordinator.send(.previous)
                case "next": coordinator.send(.next)
                case "stop": coordinator.send(.stop)
                case "skipBack": coordinator.send(.seekRelative(-10))
                case "skipForward": coordinator.send(.seekRelative(10))
                case "shuffle":
                    if let on = coordinator.state.shuffle { coordinator.send(.setShuffle(!on)) }
                case "toggleRepeat":
                    let cur = coordinator.state.repeatMode ?? .off
                    coordinator.send(.setRepeat(cur == .off ? .all : cur == .all ? .one : .off))
                case "queue":
                    if coordinator.activeQueueAvailable { settings.popoverQueuePage = true }
                default: break
                }
                return
            }
        }
        if frames["popTime"]?.contains(p) == true {
            if settings.timeDisplayMode == .toggle { settings.timeDisplayFlipped.toggle() }
            return
        }
        if frames["popGear"]?.contains(p) == true {
            popover?.performClose(nil)
            openSettings()
            return
        }
        if frames["popPower"]?.contains(p) == true {
            NSApp.terminate(nil)
            return
        }
        if frames["popArtwork"]?.contains(p) == true {
            coordinator.openActiveSourceApp()
            return
        }
        if frames["popOutput"]?.contains(p) == true, let container = popoverContainer {
            presentOutputMenu(with: event, in: container)
            return
        }
        if frames["popSource"]?.contains(p) == true, let container = popoverContainer {
            presentSourceMenu(with: event, in: container)
            return
        }
        if frames["popMute"]?.contains(p) == true {
            toggleMute()
            return
        }
        if let frame = frames["popVolume"], frame.contains(p) {
            activePopoverDrag = .volume(frame)
            let fraction = sliderFraction(p, frame: frame)
            dragState.volume = fraction
            SystemVolume.set(fraction)
            return
        }
        if coordinator.canSeek, let frame = frames["popProgress"], frame.contains(p),
           let duration = coordinator.state.track?.duration {
            activePopoverDrag = .seek(frame, duration)
            pendingSeek = sliderFraction(p, frame: frame) * duration
            dragState.seek = pendingSeek
            return
        }
    }

    private func handlePopoverMouseDragged(point: NSPoint, height: CGFloat) {
        guard let drag = activePopoverDrag else { return }
        let p = NSPoint(x: point.x, y: (popoverFrames["popRootFrame"]?.height ?? height) - point.y)
        switch drag {
        case .volume(let frame):
            let fraction = sliderFraction(p, frame: frame)
            dragState.volume = fraction
            SystemVolume.set(fraction)
        case .seek(let frame, let duration):
            pendingSeek = sliderFraction(p, frame: frame) * duration
            dragState.seek = pendingSeek
        }
    }

    private func handlePopoverMouseUp(point: NSPoint, height: CGFloat) {
        if case .volume(let frame) = activePopoverDrag {
            let p = NSPoint(x: point.x, y: (popoverFrames["popRootFrame"]?.height ?? height) - point.y)
            let fraction = sliderFraction(p, frame: frame)
            dragState.settledVolume = fraction
            dragState.volumeHoldUntil = Date().addingTimeInterval(3)
            SystemVolume.set(fraction)
        }
        if case .seek = activePopoverDrag, let seek = pendingSeek {
            coordinator.send(.seek(seek))
            dragState.seekHold = seek
            dragState.seekHoldUntil = Date().addingTimeInterval(4)
        }
        activePopoverDrag = nil
        pendingSeek = nil
        dragState.volume = nil
        dragState.seek = nil
    }

    private func presentOutputMenu(with event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        let current = AudioOutputDevices.currentID
        for device in AudioOutputDevices.outputs() {
            let item = NSMenuItem(title: device.name, action: #selector(outputDeviceChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: device.id)
            item.state = device.id == current ? .on : .off
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func outputDeviceChosen(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else { return }
        AudioOutputDevices.setDefault(AudioDeviceID(number.uint32Value))
    }

    private func presentSourceMenu(with event: NSEvent, in view: NSView) {
        let menu = NSMenu()
        let auto = NSMenuItem(title: "Auto (priority)", action: #selector(sourceChosen(_:)), keyEquivalent: "")
        auto.target = self
        auto.representedObject = ""
        auto.state = settings.preferredSourceID == nil ? .on : .off
        menu.addItem(auto)
        for id in SourceID.allCases where isSourceEnabled(id) {
            let item = NSMenuItem(title: id.displayName, action: #selector(sourceChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id.rawValue
            item.state = settings.preferredSourceID == id ? .on : .off
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func sourceChosen(_ sender: NSMenuItem) {
        let raw = (sender.representedObject as? String) ?? ""
        settings.preferredSourceRaw = raw
        coordinator.setPreferredSource(raw.isEmpty ? nil : SourceID(rawValue: raw))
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
    /// Adaptive tint: surface tinted from the album cover. Translucent
    /// gets a translucent color overlay; Solid gets the cover color
    /// blended into the window background; Liquid Glass uses the
    /// glass view's own tintColor so the refraction survives.
    private func updatePopoverTint() {
        guard settings.adaptiveTint else {
            popoverTintView?.isHidden = true
            popoverGlassView?.tintColor = nil
            return
        }
        let tintView = popoverTintView
        let url = coordinator.state.track?.artworkURL
        guard url != lastTintURL || !tintComputed else { return }
        lastTintURL = url
        guard let url else { tintView?.isHidden = true; tintComputed = true; return }
        Task { @MainActor in
            guard let image = await ArtworkStore.shared.image(for: url),
                  coordinator.state.track?.artworkURL == url else { return }
            let color = await Task.detached { ArtworkStore.dominantColor(of: image) }.value
            guard let color else { return }
            switch settings.popoverMaterial {
            case .translucent:
                tintView?.layer?.backgroundColor = color.withAlphaComponent(0.42).cgColor
            case .solid:
                let blended = color.blended(withFraction: 0.45, of: NSColor.windowBackgroundColor) ?? color
                tintView?.layer?.backgroundColor = blended.cgColor
            case .glass:
                popoverGlassView?.tintColor = color.withAlphaComponent(0.5)
            }
            tintComputed = true
            tintView?.isHidden = settings.popoverMaterial == .glass
        }
    }

    /// Dominant cover color for artwork-tinted visualizers; mirrors
    /// updatePopoverTint but only runs in artwork mode.
    private func updateVisualizerArtworkTint() {
        guard settings.menuBarTintMode == .artwork || settings.popoverTintMode == .artwork
                || settings.accentModeRaw == "artwork" else {
            settings.artworkTint = nil
            return
        }
        let url = coordinator.state.track?.artworkURL
        guard url != lastVizArtURL || !vizArtComputed else { return }
        lastVizArtURL = url
        vizArtComputed = false
        guard let url else { settings.artworkTint = nil; vizArtComputed = true; return }
        Task { @MainActor in
            guard let image = await ArtworkStore.shared.image(for: url),
                  coordinator.state.track?.artworkURL == url else { return }
            let color = await Task.detached { ArtworkStore.dominantColor(of: image) }.value
            guard let color else { return }
            settings.artworkTint = Color(nsColor: color)
            vizArtComputed = true
        }
    }


    private func installOutsideClickMonitors() {
        guard outsideClickMonitors.isEmpty, let popover, popover.isShown else { return }
        let local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let popover = self.popover, popover.isShown else { return event }
            let point = NSEvent.mouseLocation
            if let frame = popover.contentViewController?.view.window?.frame, frame.contains(point) { return event }
            if let rect = self.statusButtonScreenRect(), rect.contains(point) { return event }
            self.popover?.performClose(nil)
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor in self?.popover?.performClose(nil) }
        }
        if let local { outsideClickMonitors.append(local) }
        if let global { outsideClickMonitors.append(global) }
    }

    private func removeOutsideClickMonitors() {
        for monitor in outsideClickMonitors { NSEvent.removeMonitor(monitor) }
        outsideClickMonitors.removeAll()
    }

    private func statusButtonScreenRect() -> NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    // MARK: - Status item context menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let hasSource = coordinator.activeSource != nil
        func item(_ title: String, _ action: Selector?, enabled: Bool = true) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            return entry
        }
        menu.addItem(item(coordinator.state.isPlaying ? "Pause" : "Play", #selector(menuPlayPause), enabled: hasSource))
        menu.addItem(item("Next Track", #selector(menuNext), enabled: hasSource))
        menu.addItem(item("Previous Track", #selector(menuPrevious), enabled: hasSource))
        menu.addItem(.separator())

        let sourceTitle = NSMenuItem(title: "Source", action: nil, keyEquivalent: "")
        let sourceMenu = NSMenu(title: "Source")
        let auto = NSMenuItem(title: "Auto (priority)", action: #selector(sourceChosen(_:)), keyEquivalent: "")
        auto.target = self
        auto.representedObject = ""
        auto.state = settings.preferredSourceID == nil ? .on : .off
        sourceMenu.addItem(auto)
        for id in SourceID.allCases where isSourceEnabled(id) {
            let entry = NSMenuItem(title: id.displayName, action: #selector(sourceChosen(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = id.rawValue
            entry.state = settings.preferredSourceID == id ? .on : .off
            sourceMenu.addItem(entry)
        }
        sourceTitle.submenu = sourceMenu
        menu.addItem(sourceTitle)

        let outputTitle = NSMenuItem(title: "Output", action: nil, keyEquivalent: "")
        let outputMenu = NSMenu(title: "Output")
        let current = AudioOutputDevices.currentID
        for device in AudioOutputDevices.outputs() {
            let entry = NSMenuItem(title: device.name, action: #selector(outputDeviceChosen(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = NSNumber(value: device.id)
            entry.state = device.id == current ? .on : .off
            outputMenu.addItem(entry)
        }
        outputTitle.submenu = outputMenu
        menu.addItem(outputTitle)

        let sleepTitle = NSMenuItem(title: "Sleep timer", action: nil, keyEquivalent: "")
        let sleepMenu = NSMenu(title: "Sleep timer")
        for (label, minutes) in [("Off", 0), ("15 minutes", 15), ("30 minutes", 30), ("60 minutes", 60), ("End of track", -1)] {
            let entry = NSMenuItem(title: label, action: #selector(sleepChosen(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = NSNumber(value: minutes)
            entry.state = sleepMinutesSelected == minutes ? .on : .off
            sleepMenu.addItem(entry)
        }
        sleepTitle.submenu = sleepMenu
        menu.addItem(sleepTitle)

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let quitItem = NSMenuItem(title: "Quit MenuBarPlayer", action: #selector(menuQuitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuPlayPause() { coordinator.send(.playPause) }
    @objc private func menuNext() { coordinator.send(.next) }
    @objc private func menuPrevious() { coordinator.send(.previous) }

    @objc private func sleepChosen(_ sender: NSMenuItem) {
        let minutes = (sender.representedObject as? NSNumber)?.intValue ?? 0
        armSleep(minutes: minutes)
    }

    private func armSleep(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEndOfTrackArmed = false
        sleepMinutesSelected = minutes
        if minutes > 0 {
            sleepTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
                Task { @MainActor in self?.pauseForSleep() }
            }
        } else if minutes == -1 {
            sleepEndOfTrackArmed = true
        }
    }

    private func pauseForSleep() {
        coordinator.send(.pause)
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEndOfTrackArmed = false
        sleepMinutesSelected = 0
    }

    private func noteTrackIdentityForSleep() {
        guard let track = coordinator.state.track else {
            lastTrackIdentity = nil
            return
        }
        let key = track.title + "|" + track.artist + "|" + track.album
        defer { lastTrackIdentity = key }
        guard let previous = lastTrackIdentity, previous != key else { return }
        if sleepEndOfTrackArmed { pauseForSleep() }
    }

    private func noteTrackIdentityForNotification() {
        guard let track = coordinator.state.track else {
            lastNotifiedIdentity = nil
            return
        }
        let key = track.title + "|" + track.artist + "|" + track.album
        let previous = lastNotifiedIdentity
        defer { lastNotifiedIdentity = key }
        guard settings.notificationsEnabled, let previous, previous != key else { return }
        postTrackNotification(track: track)
    }

    private func postTrackNotification(track: Track) {
        let content = UNMutableNotificationContent()
        content.title = track.title
        content.body = [track.album, track.artist]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        let requestID = "track-change"
        // Local artwork attaches immediately; remote art upgrades below.
        if let url = track.artworkURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path),
           let attachment = try? UNNotificationAttachment(identifier: "art", url: url) {
            content.attachments = [attachment]
        }
        Task { try? await center.add(UNNotificationRequest(identifier: requestID, content: content, trigger: nil)) }
        guard let url = track.artworkURL, !url.isFileURL else { return }
        Task { @MainActor in
            guard let image = await ArtworkStore.shared.image(for: url),
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return }
            let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("mbp-notif-art.png")
            guard (try? png.write(to: fileURL, options: .atomic)) != nil,
                  let attachment = try? UNNotificationAttachment(identifier: "art", url: fileURL) else { return }
            content.attachments = [attachment]
            try? await center.add(UNNotificationRequest(identifier: requestID, content: content, trigger: nil))
        }
    }

    private func getPopover() -> NSPopover {
        if let popover { return popover }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSViewController()
        popover.contentSize = NSSize(width: 360, height: 420)
        self.popover = popover
        return popover
    }

    func openSettings() {
        settings.refreshLaunchAtLogin()
        NSApp.activate(ignoringOtherApps: true)
        if let open = SettingsOpener.open {
            open()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    // MARK: - Wiring

    private func updateHoverToolTip() {
        // Native toolTip wraps or truncates past a fixed width; a custom
        // single-line panel sized to the full text avoids both.
        guard let button = statusItem.button else { return }
        button.toolTip = nil
        let axText = [coordinator.state.track?.title, coordinator.state.track?.album, coordinator.state.track?.artist]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        button.setAccessibilityLabel(axText.isEmpty ? "MenuBarPlayer" : axText)
        guard !settings.showTitle, let track = coordinator.state.track else {
            hoverText = ""
            hideHoverPanel()
            return
        }
        hoverText = [track.title, track.album, track.artist]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        if hoverPanel?.isVisible == true { showHoverPanel() }
    }

    private func scheduleHoverPanel() {
        guard !hoverText.isEmpty, !settings.showTitle else { return }
        hoverShowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showHoverPanel() }
        hoverShowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func toggleMute() {
        if let current = SystemVolume.current, current > 0.001 {
            dragState.preMute = current
            SystemVolume.set(0)
            dragState.volume = 0
        } else {
            let restored = dragState.preMute ?? 0.5
            SystemVolume.set(restored)
            dragState.volume = restored
        }
    }

    private func hideHoverPanel() {
        hoverShowWork?.cancel()
        hoverShowWork = nil
        hoverPanel?.orderOut(nil)
    }

    private func showHoverPanel() {
        guard let button = statusItem.button, let window = button.window,
              !hoverText.isEmpty,
              let screen = window.screen ?? NSScreen.main else { return }
        let panel = hoverPanelWindow()
        hoverLabel?.stringValue = hoverText
        hoverLabel?.sizeToFit()
        let textWidth = hoverLabel?.frame.width ?? 0
        let width = max(40, min(textWidth + 20, screen.frame.width - 16))
        let height: CGFloat = 24
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let x = min(max(rect.midX - width / 2, screen.frame.minX + 4), screen.frame.maxX - width - 4)
        var y = rect.minY - height - 4
        if y < screen.frame.minY + 4 { y = rect.maxY + 4 }
        hoverLabel?.frame = NSRect(x: 10, y: 3, width: max(0, width - 20), height: 18)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }

    private func hoverPanelWindow() -> NSPanel {
        if let hoverPanel { return hoverPanel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.95)
        panel.hasShadow = true
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        if let content = panel.contentView {
            content.wantsLayer = true
            content.layer?.cornerRadius = 6
            content.layer?.masksToBounds = true
        }
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.wraps = false
        panel.contentView?.addSubview(label)
        hoverLabel = label
        hoverPanel = panel
        return panel
    }

    private func observeState() {
        coordinator.$state
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let state = self.coordinator.state
                    let track = state.track
                    let trackChanged = track != self.lastPresentedTrack
                    let presentationChanged = trackChanged
                        || state.isPlaying != self.lastPresentedPlaying
                        || state.hasSession != self.lastPresentedHasSession
                    let trackKey = track.map { "\($0.title)|\($0.artist)" } ?? ""
                    self.analyzer.notePlayback(trackKey: trackKey, position: state.position, duration: track?.duration)
                    if trackChanged {
                        self.lastPresentedTrack = track
                        self.analyzer.preparePrecompute(trackKey: trackKey, path: track?.localPath)
                    }
                    guard presentationChanged else { return }
                    self.lastPresentedPlaying = state.isPlaying
                    self.lastPresentedHasSession = state.hasSession
                    if !state.hasSession {
                        ArtworkStore.shared.clear()
                    }
                    self.updateVisibility()
                    self.updateSpectrumGate()
                    self.refreshWidth()
                    self.updateHoverToolTip()
                    self.updatePopoverTint()
                    self.updateVisualizerArtworkTint()
                    self.updateMenuBarOverlays()
                    self.noteTrackIdentityForSleep()
                    self.noteTrackIdentityForNotification()
                }
            }
            .store(in: &cancellables)
    }

    private func observeSettings() {
        settings.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    Task { @MainActor in
                        guard let self else { return }
                        self.refreshWidth()
                        self.updateHoverToolTip()
                        self.updateVisibility()
                        self.updateSpectrumGate()
                        self.updateMenuBarOverlays()
                    }
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(settings.$spotifyEnabled, settings.$musicEnabled, settings.$mpdEnabled)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$mediaRemoteEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$mpdHost.combineLatest(settings.$mpdPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$mpvEnabled.merge(with: settings.$vlcEnabled)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$mpvSocketPath
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$vlcHost.combineLatest(settings.$vlcPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$jellyfinEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$jellyfinBaseURL
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$plexampEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$iinaEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$iinaSocketPath
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$swinsianEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$kodiEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$kodiUsername
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$kodiHost.combineLatest(settings.$kodiPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$jriverEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$jriverUsername
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$jriverHost.combineLatest(settings.$jriverPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$foobarEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$foobarHost.combineLatest(settings.$foobarPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$lyrionEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$lyrionHost.combineLatest(settings.$lyrionPort)
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$embyEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$embyBaseURL
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.reconcileSources() }
            }
            .store(in: &cancellables)

        settings.$popoverQueuePage
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, let popover = self.popover, popover.isShown else { return }
                DispatchQueue.main.async {
                    DispatchQueue.main.async {
                        popover.contentViewController?.view.layoutSubtreeIfNeeded()
                        popover.contentSize = popover.contentViewController?.view.fittingSize ?? popover.contentSize
                    }
                }
            }
            .store(in: &cancellables)

        settings.$hotKeyKeyCode
            .combineLatest(settings.$hotKeyModifiers)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyPopoverHotKey() }
            }
            .store(in: &cancellables)

        settings.$playPauseHotKeyKeyCode
            .combineLatest(settings.$nextHotKeyKeyCode)
            .combineLatest(settings.$previousHotKeyKeyCode)
            .combineLatest(settings.$playPauseHotKeyModifiers)
            .combineLatest(settings.$nextHotKeyModifiers)
            .combineLatest(settings.$previousHotKeyModifiers)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyTransportHotKeys() }
            }
            .store(in: &cancellables)

        settings.$preferredSourceRaw
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.coordinator.setPreferredSource(self?.settings.preferredSourceID) }
            }
            .store(in: &cancellables)

        settings.$sourcePriority
            .dropFirst()
            .sink { [weak self] priority in
                Task { @MainActor in self?.coordinator.setSourcePriority(priority) }
            }
            .store(in: &cancellables)
        settings.$sourcePriorityEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                Task { @MainActor in self?.coordinator.setSourcePriorityEnabled(enabled) }
            }
            .store(in: &cancellables)

        coordinator.$preferredSource
            .dropFirst()
            .sink { [weak self] pinned in
                guard let self, pinned == nil, !self.settings.preferredSourceRaw.isEmpty else { return }
                Task { @MainActor in self.settings.preferredSourceRaw = "" }
            }
            .store(in: &cancellables)

        settings.$popoverMaterial
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.popover?.performClose(nil)
                    self.popover = nil
                }
            }
            .store(in: &cancellables)


        settings.$adaptiveTint
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.popover?.performClose(nil)
                    self.popover = nil
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(settings.$menuBarTintMode, settings.$popoverTintMode, settings.$accentModeRaw)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.lastVizArtURL = nil
                    self.vizArtComputed = false
                    self.updateVisualizerArtworkTint()
                }
            }
            .store(in: &cancellables)

        settings.$notificationsEnabled
            .dropFirst()
            .sink { enabled in
                guard enabled else { return }
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
            .store(in: &cancellables)
    }

    private func reconcileSources() {
        setMediaRemoteSource()
        setAppleSource(.spotify, enabled: settings.spotifyEnabled)
        setAppleSource(.appleMusic, enabled: settings.musicEnabled)
        setAppleSource(.swinsian, enabled: settings.swinsianEnabled)

        let desiredConfig = "\(settings.mpdHost):\(settings.mpdPort)"
        if settings.mpdEnabled {
            if coordinator.isAttached(.mpd) && currentMPDConfig != desiredConfig {
                coordinator.detach(.mpd)
            }
            if !coordinator.isAttached(.mpd) {
                let port = UInt16(clamping: settings.mpdPort)
                coordinator.attach(MPDSource(host: settings.mpdHost, port: port == 0 ? 6600 : port))
                currentMPDConfig = desiredConfig
            }
        } else if coordinator.isAttached(.mpd) {
            coordinator.detach(.mpd)
            currentMPDConfig = ""
        }

        let desiredMPVConfig = settings.mpvSocketPath
        if settings.mpvEnabled {
            if coordinator.isAttached(.mpv) && currentMPVConfig != desiredMPVConfig {
                coordinator.detach(.mpv)
            }
            if !coordinator.isAttached(.mpv) {
                coordinator.attach(MPVSource(socketPath: settings.mpvSocketPath))
                currentMPVConfig = desiredMPVConfig
            }
        } else if coordinator.isAttached(.mpv) {
            coordinator.detach(.mpv)
            currentMPVConfig = ""
        }

        let vlcPort = settings.vlcPort == 0 ? 8080 : settings.vlcPort
        let desiredVLCConfig = "\(settings.vlcHost):\(vlcPort)"
        if settings.vlcEnabled {
            if coordinator.isAttached(.vlc) && currentVLCConfig != desiredVLCConfig {
                coordinator.detach(.vlc)
            }
            if !coordinator.isAttached(.vlc) {
                coordinator.attach(VLCSource(host: settings.vlcHost, port: vlcPort))
                currentVLCConfig = desiredVLCConfig
            }
        } else if coordinator.isAttached(.vlc) {
            coordinator.detach(.vlc)
            currentVLCConfig = ""
        }
        if settings.jellyfinEnabled {
            let desiredJellyfinConfig = settings.jellyfinBaseURL
            if coordinator.isAttached(.jellyfin) && currentJellyfinConfig != desiredJellyfinConfig {
                coordinator.detach(.jellyfin)
            }
            if !coordinator.isAttached(.jellyfin) {
                coordinator.attach(JellyfinSource(baseURL: settings.jellyfinBaseURL))
                currentJellyfinConfig = desiredJellyfinConfig
            }
        } else if coordinator.isAttached(.jellyfin) {
            coordinator.detach(.jellyfin)
            currentJellyfinConfig = ""
        }
        if settings.plexampEnabled {
            if !coordinator.isAttached(.plexamp) {
                coordinator.attach(PlexampSource())
                currentPlexampConfig = "local"
            }
        } else if coordinator.isAttached(.plexamp) {
            coordinator.detach(.plexamp)
            currentPlexampConfig = ""
        }
        if settings.iinaEnabled {
            let desiredIINAConfig = settings.iinaSocketPath
            if coordinator.isAttached(.iina) && currentIINAConfig != desiredIINAConfig {
                coordinator.detach(.iina)
            }
            if !coordinator.isAttached(.iina) {
                coordinator.attach(MPVSource(socketPath: settings.iinaSocketPath, id: .iina, displayName: "IINA"))
                currentIINAConfig = desiredIINAConfig
            }
        } else if coordinator.isAttached(.iina) {
            coordinator.detach(.iina)
            currentIINAConfig = ""
        }
        let kodiPort = settings.kodiPort == 0 ? 8080 : settings.kodiPort
        let desiredKodiConfig = "\(settings.kodiHost):\(kodiPort):\(settings.kodiUsername)"
        if settings.kodiEnabled {
            if coordinator.isAttached(.kodi) && currentKodiConfig != desiredKodiConfig {
                coordinator.detach(.kodi)
            }
            if !coordinator.isAttached(.kodi) {
                coordinator.attach(KodiSource(host: settings.kodiHost, port: kodiPort, username: settings.kodiUsername))
                currentKodiConfig = desiredKodiConfig
            }
        } else if coordinator.isAttached(.kodi) {
            coordinator.detach(.kodi)
            currentKodiConfig = ""
        }
        let jriverPort = settings.jriverPort == 0 ? 52199 : settings.jriverPort
        let desiredJRiverConfig = "\(settings.jriverHost):\(jriverPort):\(settings.jriverUsername)"
        if settings.jriverEnabled {
            if coordinator.isAttached(.jriver) && currentJRiverConfig != desiredJRiverConfig {
                coordinator.detach(.jriver)
            }
            if !coordinator.isAttached(.jriver) {
                coordinator.attach(JRiverSource(host: settings.jriverHost, port: jriverPort, username: settings.jriverUsername))
                currentJRiverConfig = desiredJRiverConfig
            }
        } else if coordinator.isAttached(.jriver) {
            coordinator.detach(.jriver)
            currentJRiverConfig = ""
        }
        let foobarPort = settings.foobarPort == 0 ? 8880 : settings.foobarPort
        let desiredFoobarConfig = "\(settings.foobarHost):\(foobarPort)"
        if settings.foobarEnabled {
            if coordinator.isAttached(.foobar) && currentFoobarConfig != desiredFoobarConfig {
                coordinator.detach(.foobar)
            }
            if !coordinator.isAttached(.foobar) {
                coordinator.attach(FoobarSource(host: settings.foobarHost, port: foobarPort))
                currentFoobarConfig = desiredFoobarConfig
            }
        } else if coordinator.isAttached(.foobar) {
            coordinator.detach(.foobar)
            currentFoobarConfig = ""
        }
        let lyrionPort = settings.lyrionPort == 0 ? 9000 : settings.lyrionPort
        let desiredLyrionConfig = "\(settings.lyrionHost):\(lyrionPort)"
        if settings.lyrionEnabled {
            if coordinator.isAttached(.lyrion) && currentLyrionConfig != desiredLyrionConfig {
                coordinator.detach(.lyrion)
            }
            if !coordinator.isAttached(.lyrion) {
                coordinator.attach(LyrionSource(host: settings.lyrionHost, port: lyrionPort))
                currentLyrionConfig = desiredLyrionConfig
            }
        } else if coordinator.isAttached(.lyrion) {
            coordinator.detach(.lyrion)
            currentLyrionConfig = ""
        }
        if settings.embyEnabled {
            let desiredEmbyConfig = settings.embyBaseURL
            if coordinator.isAttached(.emby) && currentEmbyConfig != desiredEmbyConfig {
                coordinator.detach(.emby)
            }
            if !coordinator.isAttached(.emby) {
                coordinator.attach(EmbySource(baseURL: settings.embyBaseURL))
                currentEmbyConfig = desiredEmbyConfig
            }
        } else if coordinator.isAttached(.emby) {
            coordinator.detach(.emby)
            currentEmbyConfig = ""
        }
    }

    private func setMediaRemoteSource() {
        if settings.mediaRemoteEnabled && !coordinator.isAttached(.mediaRemote) {
            coordinator.attach(MediaRemoteSource())
        } else if !settings.mediaRemoteEnabled && coordinator.isAttached(.mediaRemote) {
            coordinator.detach(.mediaRemote)
        }
    }

    private func setAppleSource(_ id: SourceID, enabled: Bool) {
        if enabled && !coordinator.isAttached(id) {
            coordinator.attach(AppleScriptSource(id: id))
        } else if !enabled && coordinator.isAttached(id) {
            coordinator.detach(id)
        }
    }

    private func updateVisibility() {
        guard let statusItem else { return }
        let shouldHide = !settings.showMenuBarItem || (settings.autoHide && !coordinator.state.hasSession) || (settings.pausedMenuBarDisplay == .hide && !coordinator.state.isPlaying)
        if shouldHide && statusItem.isVisible {
            popover?.performClose(nil)
            statusItem.isVisible = false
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

    private func updateSpectrumGate() {
        let menuBarVisible = statusItem?.isVisible == true && !overlayHiddenForMissionControl
        let popoverVisible = popover?.isShown == true
        let shouldRun = coordinator.state.isPlaying
            && ((settings.menuBarVisualizer && menuBarVisible) || (settings.popoverVisualizer && popoverVisible))
        if shouldRun && !analyzer.isRunning {
            analyzer.start()
        } else if !shouldRun && analyzer.isRunning {
            analyzer.stop()
        }
    }
}
