import AppKit
import Combine
import SwiftUI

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

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        reconcileSources()
        observeState()
        observeSettings()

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
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.image = NSImage()

        let view = MenuBarView()
            .environmentObject(coordinator)
            .environmentObject(settings)
            .environmentObject(analyzer)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 140, height: 22)
        button.addSubview(hosting)
        hostingView = hosting
        statusItem.isVisible = true
    }

    private func refreshWidth() {
        guard let hostingView, let button = statusItem?.button else { return }
        let height = button.bounds.height > 0 ? button.bounds.height : 22
        let width = max(hostingView.fittingSize.width, 28)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        statusItem.length = width
    }

    @objc private func togglePopover(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
            return
        }
        guard let button = statusItem.button else { return }
        let popover = getPopover()
        // Refit at every show: artwork and error lines change the height.
        if let controller = popover.contentViewController {
            popover.contentSize = controller.view.fittingSize
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            refreshWidth()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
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
        self.popover = popover
        return popover
    }

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsItem(_:)), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit MenuBarPlayer", action: #selector(quitApp(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func openSettingsItem(_ sender: Any?) {
        openSettings()
    }

    @objc private func quitApp(_ sender: Any?) {
        NSApp.terminate(nil)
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
