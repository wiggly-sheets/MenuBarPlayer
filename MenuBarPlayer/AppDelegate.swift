import AppKit
import UserNotifications
import CoreAudio
import Combine
import SwiftUI

/// Composition root: owns the status item, popover, sleep timer, track
/// notifications and source reconciler, and opens the settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let coordinator = Coordinator()
    let settings = AppSettings()
    let analyzer = SpectrumAnalyzer()

    private var cancellables: Set<AnyCancellable> = []
    private var keyMonitor: Any?
    private var resignCloseWork: DispatchWorkItem?
    private let globalHotKeys = GlobalHotKeys()
    private var popoverCloseObserver: Any?
    private var displayObserver: Any?
    private var screenObserver: Any?
    private var lastPresentedTrack: Track?
    private var lastPresentedPlaying: Bool?
    private var lastPresentedHasSession: Bool?

    private lazy var sleepTimerController = SleepTimerController(coordinator: coordinator)
    private lazy var trackNotifier = TrackNotifier(coordinator: coordinator, settings: settings)
    private lazy var sourceReconciler = SourceReconciler(coordinator: coordinator, settings: settings)
    private lazy var statusController: StatusItemController = {
        let controller = StatusItemController(coordinator: coordinator, settings: settings, analyzer: analyzer)
        controller.popoverIsShown = { [weak self] in self?.popoverController.isShown == true }
        controller.closePopover = { [weak self] in self?.popoverController.close() }
        controller.togglePopover = { [weak self] in self?.popoverController.togglePopover() }
        controller.onCancelResignClose = { [weak self] in
            self?.resignCloseWork?.cancel()
            self?.resignCloseWork = nil
        }
        controller.onHideStatusItem = { [weak self] in self?.hoverToolTip.itemHidden() }
        controller.onStatusItemReady = { [weak self] item, hosting in
            self?.hoverToolTip.install(on: hosting, statusItem: item)
            self?.popoverController.statusItem = item
        }
        return controller
    }()
    private lazy var hoverToolTip: HoverToolTipController = {
        let controller = HoverToolTipController(coordinator: coordinator, settings: settings)
        controller.popoverIsShown = { [weak self] in self?.popoverController.isShown == true }
        return controller
    }()
    private lazy var popoverController: PopoverWindowController = {
        let controller = PopoverWindowController(coordinator: coordinator, settings: settings, analyzer: analyzer)
        controller.refreshWidth = { [weak self] in self?.statusController.refreshWidth() }
        controller.beforeShowing = { [weak self] in self?.hoverToolTip.clear() }
        controller.updateSpectrumGate = { [weak self] in self?.statusController.updateSpectrumGate() }
        controller.updateHoverToolTip = { [weak self] in self?.hoverToolTip.update() }
        controller.updateMenuBarOverlays = { [weak self] in self?.statusController.updateMenuBarOverlays() }
        controller.openSettings = { [weak self] in self?.openSettings() }
        return controller
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        applyGlobalHotKeys()
        applyTransportHotKeys()
        popoverCloseObserver = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.popoverController.didClose()
                self?.statusController.updateSpectrumGate()
                self?.hoverToolTip.update()
            }
        }
        displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.statusController.updateMenuBarOverlays()
                self?.statusController.updateSpectrumGate()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.statusController.refreshWidth()
                self?.statusController.updateMenuBarOverlays()
                self?.statusController.updateSpectrumGate()
            }
        }
        sourceReconciler.reconcile()
        observeState()
        observeSettings()
        coordinator.sourcePriority = settings.sourcePriority
        coordinator.sourcePriorityEnabled = settings.sourcePriorityEnabled

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, self.popoverController.isShown {
                self.popoverController.close()
                return nil
            }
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
            Task { @MainActor in self?.statusController.refreshWidth() }
        }
        statusController.updateVisibility()
    }

    func applicationWillTerminate(_ notification: Notification) {
        for id in SourceID.allCases { coordinator.detach(id) }
        analyzer.stop()
        sleepTimerController.invalidateTimer()
        globalHotKeys.shutdown()
        if let popoverCloseObserver {
            NotificationCenter.default.removeObserver(popoverCloseObserver)
            self.popoverCloseObserver = nil
        }
        if let displayObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayObserver)
            self.displayObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        popoverController.removeOutsideClickMonitors()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        // Clicking the status item can resign active just before its mouse-down
        // is dispatched. Wait a beat so that click can close the popover instead
        // of seeing it already closed and reopening it.
        resignCloseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.resignCloseWork = nil
            guard !NSApp.isActive else { return }
            if self.popoverController.isShown { self.popoverController.close() }
            self.hoverToolTip.hideHoverPanel()
        }
        resignCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit MenuBarPlayer", action: #selector(menuQuitApp), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        statusController.setup(menu: menu, menuDelegate: self)
    }

    private func applyGlobalHotKeys() {
        guard settings.hotKeyKeyCode >= 0 else {
            globalHotKeys.unregister(id: 1)
            settings.hotKeyError = nil
            return
        }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(settings.hotKeyModifiers))
        let ok = globalHotKeys.register(
            id: 1,
            keyCode: UInt32(settings.hotKeyKeyCode),
            carbonModifiers: GlobalHotKeys.carbonModifiers(from: flags)
        ) { [weak self] in
            Task { @MainActor in self?.popoverController.togglePopover() }
        }
        settings.hotKeyError = ok ? nil : "That shortcut could not be registered — it may already be in use by another app."
    }

    private func applyTransportHotKeys() {
        var failed = false
        func apply(id: UInt32, keyCode: Int, modifiers: Int, command: PlaybackCommand) -> Bool {
            guard keyCode >= 0 else {
                globalHotKeys.unregister(id: id)
                return true
            }
            let flags = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
            return globalHotKeys.register(id: id, keyCode: UInt32(keyCode), carbonModifiers: GlobalHotKeys.carbonModifiers(from: flags)) { [weak self] in
                Task { @MainActor in self?.coordinator.send(command) }
            }
        }
        if !apply(id: 2, keyCode: settings.playPauseHotKeyKeyCode, modifiers: settings.playPauseHotKeyModifiers, command: .playPause) { failed = true }
        if !apply(id: 3, keyCode: settings.nextHotKeyKeyCode, modifiers: settings.nextHotKeyModifiers, command: .next) { failed = true }
        if !apply(id: 4, keyCode: settings.previousHotKeyKeyCode, modifiers: settings.previousHotKeyModifiers, command: .previous) { failed = true }
        settings.transportHotKeyError = failed ? "A transport shortcut could not be registered — it may already be in use by another app." : nil
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuQuitApp() {
        NSApp.terminate(nil)
    }

    @objc private func outputDeviceChosen(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else { return }
        AudioOutputDevices.setDefault(AudioDeviceID(number.uint32Value))
    }

    @objc private func sourceChosen(_ sender: NSMenuItem) {
        let raw = (sender.representedObject as? String) ?? ""
        settings.preferredSourceRaw = raw
        coordinator.setPreferredSource(raw.isEmpty ? nil : SourceID(rawValue: raw))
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
        menu.addItem(item(coordinator.state.isPlaying ? "Pause" : "Play", #selector(menuPlayPause), enabled: hasSource && coordinator.canSend(.playPause)))
        menu.addItem(item("Next Track", #selector(menuNext), enabled: hasSource && coordinator.canSend(.next)))
        menu.addItem(item("Previous Track", #selector(menuPrevious), enabled: hasSource && coordinator.canSend(.previous)))
        menu.addItem(.separator())

        let sourceTitle = NSMenuItem(title: "Source", action: nil, keyEquivalent: "")
        let sourceMenu = NSMenu(title: "Source")
        let auto = NSMenuItem(title: "Auto (priority)", action: #selector(sourceChosen(_:)), keyEquivalent: "")
        auto.target = self
        auto.representedObject = ""
        auto.state = settings.preferredSourceID == nil ? .on : .off
        sourceMenu.addItem(auto)
        for id in SourceID.allCases where settings.isSourceEnabled(id) {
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
            entry.state = sleepTimerController.selectedMinutes == minutes ? .on : .off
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
        sleepTimerController.arm(minutes: minutes)
    }

    func openSettings() {
        if popoverController.isShown { popoverController.close() }
        settings.refreshLaunchAtLogin()
        NSApp.activate(ignoringOtherApps: true)
        if let open = SettingsOpener.open {
            open()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    // MARK: - Wiring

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
                        if self.settings.seekBarStyle != .flat, self.popoverController.isShown {
                            let lookup = self.coordinator.activeSource == .mediaRemote ? track.map(WaveformLookup.init) : nil
                            self.analyzer.preparePrecompute(trackKey: trackKey, path: track?.localPath, lookup: lookup)
                        } else {
                            self.analyzer.cancelPrecompute()
                        }
                    }
                    guard presentationChanged else { return }
                    self.lastPresentedPlaying = state.isPlaying
                    self.lastPresentedHasSession = state.hasSession
                    if !state.hasSession {
                        ArtworkStore.shared.clear()
                    }
                    self.statusController.updateVisibility()
                    self.statusController.updateSpectrumGate()
                    self.statusController.refreshWidth()
                    self.hoverToolTip.update()
                    self.popoverController.updatePopoverTint()
                    self.popoverController.updateVisualizerArtworkTint()
                    self.statusController.updateMenuBarOverlays()
                    self.sleepTimerController.noteTrack()
                    self.trackNotifier.noteTrack()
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
                        self.statusController.refreshWidth()
                        self.hoverToolTip.update()
                        self.statusController.updateVisibility()
                        self.statusController.updateSpectrumGate()
                        self.popoverController.updatePopoverTint()
                        self.popoverController.updateVisualizerArtworkTint()
                        self.statusController.updateMenuBarOverlays()
                    }
                }
            }
            .store(in: &cancellables)

        sourceReconciler.observeSettings()
        popoverController.observeSettings()

        settings.$hotKeyKeyCode
            .combineLatest(settings.$hotKeyModifiers)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyGlobalHotKeys() }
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

        settings.$notificationsEnabled
            .dropFirst()
            .sink { enabled in
                guard enabled else { return }
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
            .store(in: &cancellables)
    }

}
