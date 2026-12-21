import AppKit
import Combine
import SwiftUI

/// Owns the popover window: content hosting, material backing, tint,
/// anchoring, AppKit hit-testing and drag handling.
@MainActor
final class PopoverWindowController {
    private let coordinator: Coordinator
    private let settings: AppSettings
    private let analyzer: SpectrumAnalyzer
    private let visualizerCache = PopoverVisualizerCache()
    private let dragState = PopoverDragState()
    private var cancellables: Set<AnyCancellable> = []
    weak var statusItem: NSStatusItem?

    private var popover: NSPopover?
    private var popoverFrames: [String: CGRect] = [:]
    private weak var popoverContainer: PopoverContainerView?
    private enum PopoverDrag { case volume(CGRect); case seek(CGRect, Double); case queue(Int) }
    private var activePopoverDrag: PopoverDrag?
    private var pendingSeek: Double?
    private var pendingQueueSource: SourceID?
    private weak var popoverTintView: NSView?
    private weak var popoverGlassView: NSGlassEffectView?
    private weak var solidBackingView: NSView?
    private var lastTintURL: URL?
    private var tintComputed = false
    private var lastPopoverTintColor: NSColor?
    private var lastVizArtURL: URL?
    private var vizArtComputed = false
    private var vizArtLoading = false
    private var anchorWindow: NSWindow?
    private var outsideClickMonitors: [Any] = []

    var refreshWidth: () -> Void = {}
    var beforeShowing: () -> Void = {}
    var updateSpectrumGate: () -> Void = {}
    var updateHoverToolTip: () -> Void = {}
    var updateMenuBarOverlays: () -> Void = {}
    var openSettings: () -> Void = {}

    init(coordinator: Coordinator, settings: AppSettings, analyzer: SpectrumAnalyzer) {
        self.coordinator = coordinator
        self.settings = settings
        self.analyzer = analyzer
    }

    var isShown: Bool { popover?.isShown == true }

    func close() {
        popover?.performClose(nil)
    }

    func discard() {
        popover?.performClose(nil)
        popover = nil
    }

    func didClose() {
        hideAnchorWindow()
        removeOutsideClickMonitors()
        settings.popoverQueuePage = false
        popover?.contentViewController = nil
    }

    func observeSettings() {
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
                    self.vizArtLoading = false
                    self.updateVisualizerArtworkTint()
                }
            }
            .store(in: &cancellables)
    }

    func togglePopover() {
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
        beforeShowing()
        NSApp.activate(ignoringOtherApps: true)
        if let statusItem, statusItem.isVisible, let button = statusItem.button {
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
        updateHoverToolTip()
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

    /// Fresh container + hosting view per show: SwiftUI controls inside the
    /// popover never receive clicks (same failure as the status item), so
    /// AppKit hit-tests frames reported via PreferenceKey.
    private func makePopoverContent() -> NSViewController {
        let view = PopoverView(
            visualizerCache: visualizerCache,
            onOpenSettings: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    self.popover?.performClose(nil)
                    self.openSettings()
                }
            },
            onQuit: { NSApp.terminate(nil) },
            onToggleMute: { [weak self] in self?.toggleMute() },
            onMaxVolume: { [weak self] in
                Task { @MainActor in self?.maximizeVolume() }
            },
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
        container.onDragCancelled = { [weak self] in
            guard let self else { return }
            let cleanup = {
                self.activePopoverDrag = nil
                self.pendingSeek = nil
                self.pendingQueueSource = nil
                self.dragState.volume = nil
                self.dragState.seek = nil
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated { cleanup() }
            } else {
                Task { @MainActor in cleanup() }
            }
        }
        container.onEffectiveAppearanceChange = { [weak self] in
            let update = {
                guard let self else { return }
                self.refreshPopoverBacking()
                if let tint = self.lastPopoverTintColor {
                    self.applyPopoverTint(tint)
                }
                self.updateMenuBarOverlays()
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated { update() }
            } else {
                Task { @MainActor in update() }
            }
        }
        popoverContainer = container
        solidBackingView = nil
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
            solidBackingView = backing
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
        pendingQueueSource = nil
        let frames = popoverFrames
        if frames["popQueueBack"]?.contains(p) == true {
            settings.popoverQueuePage = false
            return
        }
        if frames["popSettings"]?.contains(p) == true {
            popover?.performClose(nil)
            openSettings()
            return
        }
        for (name, frame) in frames where name.hasPrefix("queue-") && frame.contains(p) {
            if let pos = Int(name.dropFirst(6)) {
                activePopoverDrag = .queue(pos)
                pendingQueueSource = coordinator.activeSource
                return
            }
        }
        let hasSource = coordinator.activeSource != nil
        if hasSource {
            for (name, frame) in frames where name.hasPrefix("ctl-") && frame.contains(p) {
                let rawControl = String(name.dropFirst(4))
                guard let control = TransportControl(rawValue: rawControl), coordinator.canUse(control) else {
                    return
                }
                dragState.flashPressed(control)
                switch rawControl {
                case "playPause": coordinator.send(.playPause)
                case "previous": coordinator.send(.previous)
                case "next": coordinator.send(.next)
                case "stop": coordinator.send(.stop)
                case "skipBack": coordinator.send(.seekRelative(-10))
                case "skipForward": coordinator.send(.seekRelative(10))
                case "shuffle":
                    if let on = coordinator.state.shuffle { coordinator.send(.setShuffle(!on)) }
                case "toggleRepeat":
                    if let cur = coordinator.state.repeatMode {
                        coordinator.send(.setRepeat(AppleScriptSource.nextRepeatMode(cur, id: coordinator.activeSource)))
                    }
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
        if frames["popMute"]?.contains(p) == true {
            toggleMute()
            return
        }
        if frames["popMax"]?.contains(p) == true {
            maximizeVolume()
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
        case .queue:
            break
        }
    }

    private func handlePopoverMouseUp(point: NSPoint, height: CGFloat) {
        if case .volume(let frame) = activePopoverDrag {
            let p = NSPoint(x: point.x, y: (popoverFrames["popRootFrame"]?.height ?? height) - point.y)
            let fraction = sliderFraction(p, frame: frame)
            dragState.settledVolume = fraction
            dragState.volumeHoldUntil = Date().addingTimeInterval(3)
            SystemVolume.set(fraction)
            dragState.volume = nil
        }
        if case .seek = activePopoverDrag, let seek = pendingSeek {
            coordinator.send(.seek(seek))
            dragState.seekHold = seek
            dragState.seekHoldUntil = Date().addingTimeInterval(4)
        }
        if case .queue(let pos) = activePopoverDrag {
            if settings.popoverQueuePage, coordinator.activeSource == pendingQueueSource {
                coordinator.send(.playAtPosition(pos))
                settings.popoverQueuePage = false
            }
        }
        activePopoverDrag = nil
        pendingSeek = nil
        pendingQueueSource = nil
        dragState.seek = nil
    }

    /// Adaptive tint: surface tinted from the album cover. Translucent
    /// gets a translucent color overlay; Solid gets the cover color
    /// blended into the window background; Liquid Glass uses the
    /// glass view's own tintColor so the refraction survives.
    private func clearPopoverTint() {
        lastPopoverTintColor = nil
        popoverTintView?.isHidden = true
        popoverTintView?.layer?.backgroundColor = nil
        popoverGlassView?.tintColor = nil
    }

    private func applyPopoverTint(_ color: NSColor) {
        lastPopoverTintColor = color
        let appearance = popoverContainer?.effectiveAppearance ?? NSApp.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            switch settings.popoverMaterial {
            case .translucent:
                popoverTintView?.isHidden = false
                popoverTintView?.layer?.backgroundColor = color.withAlphaComponent(0.42).cgColor
            case .solid:
                let blended = color.blended(withFraction: 0.45, of: NSColor.windowBackgroundColor) ?? color
                popoverTintView?.isHidden = false
                popoverTintView?.layer?.backgroundColor = blended.cgColor
            case .glass:
                popoverTintView?.isHidden = true
                popoverTintView?.layer?.backgroundColor = nil
                popoverGlassView?.tintColor = color.withAlphaComponent(0.5)
            }
        }
    }

    private func refreshPopoverBacking() {
        guard let backing = solidBackingView else { return }
        backing.effectiveAppearance.performAsCurrentDrawingAppearance {
            backing.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    func updatePopoverTint() {
        guard settings.adaptiveTint else {
            lastTintURL = nil
            tintComputed = false
            clearPopoverTint()
            return
        }
        let url = coordinator.state.track?.artworkURL
        guard url != lastTintURL || !tintComputed else { return }
        lastTintURL = url
        clearPopoverTint()
        guard let url else { tintComputed = true; return }
        tintComputed = false
        Task { @MainActor in
            guard let image = await ArtworkStore.shared.image(for: url),
                  coordinator.state.track?.artworkURL == url else { return }
            let color = await Task.detached { ArtworkStore.dominantColor(of: image) }.value
            guard coordinator.state.track?.artworkURL == url else { return }
            guard let color else {
                clearPopoverTint()
                tintComputed = true
                return
            }
            applyPopoverTint(color)
            tintComputed = true
        }
    }

    private func setArtworkTint(_ color: Color?) {
        guard settings.artworkTint != color else { return }
        settings.artworkTint = color
    }

    /// Dominant cover color for artwork-tinted visualizers; mirrors
    /// updatePopoverTint but only runs in artwork mode.
    func updateVisualizerArtworkTint() {
        guard settings.menuBarTintMode == .artwork || settings.popoverTintMode == .artwork
                || settings.accentModeRaw == "artwork" else {
            lastVizArtURL = nil
            vizArtComputed = false
            vizArtLoading = false
            setArtworkTint(nil)
            return
        }
        let url = coordinator.state.track?.artworkURL
        if url == lastVizArtURL {
            guard !vizArtComputed && !vizArtLoading else { return }
        } else {
            lastVizArtURL = url
            vizArtComputed = false
        }
        vizArtLoading = false
        setArtworkTint(nil)
        guard let url else { vizArtComputed = true; return }
        vizArtLoading = true
        Task { @MainActor in
            defer { if lastVizArtURL == url { vizArtLoading = false } }
            guard let image = await ArtworkStore.shared.image(for: url),
                  coordinator.state.track?.artworkURL == url else { return }
            let color = await Task.detached { ArtworkStore.dominantColor(of: image) }.value
            guard coordinator.state.track?.artworkURL == url else { return }
            guard let color else {
                setArtworkTint(nil)
                vizArtComputed = true
                return
            }
            setArtworkTint(Color(nsColor: color))
            vizArtComputed = true
        }
    }

    private func installOutsideClickMonitors() {
        guard outsideClickMonitors.isEmpty, let popover, popover.isShown else { return }
        let local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let popover = self.popover, popover.isShown else { return event }
            let point = NSEvent.mouseLocation
            if let frame = popover.contentViewController?.view.window?.frame, frame.contains(point) { return event }
            if let buttonWindow = self.statusItem?.button?.window, event.window === buttonWindow { return event }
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

    func removeOutsideClickMonitors() {
        for monitor in outsideClickMonitors { NSEvent.removeMonitor(monitor) }
        outsideClickMonitors.removeAll()
    }

    private func statusButtonScreenRect() -> NSRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func toggleMute() {
        let displayed = dragState.settledVolume ?? dragState.volume ?? SystemVolume.current ?? 0
        if displayed > 0.001 {
            dragState.preMute = displayed
            SystemVolume.set(0)
            dragState.settledVolume = 0
        } else {
            let restored = dragState.preMute ?? 0.5
            SystemVolume.set(restored)
            dragState.settledVolume = restored
        }
        dragState.volume = nil
        dragState.volumeHoldUntil = Date().addingTimeInterval(3)
    }

    private func maximizeVolume() {
        SystemVolume.set(1)
        dragState.volume = nil
        dragState.settledVolume = 1
        dragState.volumeHoldUntil = Date().addingTimeInterval(3)
    }

    private func getPopover() -> NSPopover {
        if let popover { return popover }
        let popover = NSPopover()
        // Outside clicks are handled by the mouse monitors; .transient would
        // close on the status-item mouse-down and the click would reopen it.
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.contentViewController = NSViewController()
        popover.contentSize = NSSize(width: 360, height: 420)
        self.popover = popover
        return popover
    }
}
