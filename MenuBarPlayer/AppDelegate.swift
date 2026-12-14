import AppKit
import Combine
import SwiftUI

/// Hosting view that intercepts mouseDown so AppKit can hit-test the
/// transport buttons: SwiftUI buttons inside a status item hosting view do
/// not reliably receive clicks.

final class StatusHostingView<Content: View>: NSHostingView<Content> {
    var onMouseDown: ((NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
    }
}

/// Owns the status item, popover and settings window, and wires the playback
/// sources into the coordinator.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = Coordinator()
    let settings = AppSettings()
    let analyzer = SpectrumAnalyzer()

    private var statusItem: NSStatusItem!
    private var hostingView: NSView?
    private var popover: NSPopover?
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var currentMPDConfig = ""
    private var keyMonitor: Any?
    private var controlFrames: [String: CGRect] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        reconcileSources()
        observeState()
        observeSettings()
        coordinator.setPreferredSource(settings.preferredSourceID)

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
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "MenuBarPlayerMainStatusItem"
        guard let button = statusItem.button else { return }
        button.image = NSImage()

        let view = MenuBarView(
            onControlFrames: { [weak self] frames in
                Task { @MainActor in self?.controlFrames = frames }
            }
        )
            .environmentObject(coordinator)
            .environmentObject(settings)
            .environmentObject(analyzer)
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
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit MenuBarPlayer", action: #selector(menuQuitApp), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        hosting.menu = menu
        button.addSubview(hosting)
        hostingView = hosting
        statusItem.isVisible = true
    }

    private func refreshWidth() {
        guard let hostingView, let button = statusItem?.button else { return }
        let barHeight = button.bounds.height > 0 ? button.bounds.height : 22
        let width = max(hostingView.fittingSize.width, 28)
        hostingView.frame = NSRect(x: 0, y: (barHeight - 22) / 2, width: width, height: 22)
        statusItem.length = width
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        let popover = getPopover()
        // Refit at every show: artwork and error lines change the height.
        if let controller = popover.contentViewController {
            popover.contentSize = controller.view.fittingSize
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            refreshWidth()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    /// Transport buttons are hit-tested in AppKit because SwiftUI buttons
    /// inside the status item hosting view never receive the click.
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
        togglePopover()
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuitApp() {
        NSApp.terminate(nil)
    }

    private func getPopover() -> NSPopover {
        if let popover { return popover }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let view = PopoverView(
            onOpenSettings: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    self.popover?.performClose(nil)
                    self.openSettings()
                }
            },
            onQuit: { NSApp.terminate(nil) }
        )
        .environmentObject(coordinator)
        .environmentObject(settings)
        .environmentObject(analyzer)
        let controller = NSHostingController(rootView: view)
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        switch settings.popoverMaterial {
        case .glass:
            // System default popover material (Liquid Glass on macOS 26+).
            break
        case .translucent:
            let backing = NSVisualEffectView()
            backing.material = .popover
            backing.blendingMode = .behindWindow
            backing.state = .active
            backing.frame = controller.view.bounds
            backing.autoresizingMask = [.width, .height]
            controller.view.addSubview(backing, positioned: .below, relativeTo: nil)
        case .solid:
            let backing = NSView()
            backing.wantsLayer = true
            backing.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            backing.frame = controller.view.bounds
            backing.autoresizingMask = [.width, .height]
            controller.view.addSubview(backing, positioned: .below, relativeTo: nil)
        }
        self.popover = popover
        return popover
    }

    func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView()
                .environmentObject(settings)
                .environmentObject(coordinator)
                .environmentObject(analyzer)
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 460, height: 520))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Wiring

    private func observeState() {
        coordinator.$state
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.updateVisibility()
                    self.updateSpectrumGate()
                    self.refreshWidth()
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
                        self.updateVisibility()
                        self.updateSpectrumGate()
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

        settings.$preferredSourceRaw
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.coordinator.setPreferredSource(self?.settings.preferredSourceID) }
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
    }

    private func reconcileSources() {
        setMediaRemoteSource()
        setAppleSource(.spotify, enabled: settings.spotifyEnabled)
        setAppleSource(.appleMusic, enabled: settings.musicEnabled)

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
        let shouldHide = settings.autoHide && !coordinator.state.hasSession
        if shouldHide && statusItem.isVisible {
            popover?.performClose(nil)
            statusItem.isVisible = false
        } else if !shouldHide && !statusItem.isVisible {
            statusItem.isVisible = true
            refreshWidth()
        }
    }

    private func updateSpectrumGate() {
        let shouldRun = settings.showVisualizer && coordinator.state.isPlaying
        if shouldRun && !analyzer.isRunning {
            analyzer.start()
        } else if !shouldRun && analyzer.isRunning {
            analyzer.stop()
        }
    }
}
