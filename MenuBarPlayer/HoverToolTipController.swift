import AppKit

/// Custom single-line hover tooltip for the menu bar item.
@MainActor
final class HoverToolTipController {
    private weak var statusItem: NSStatusItem?
    private let coordinator: Coordinator
    private let settings: AppSettings
    private var hoverPointerInside = false
    private var hoverOwner: HoverTrackingOwner?
    private var hoverPanel: NSPanel?
    private var hoverLabel: NSTextField?
    private var hoverText = ""
    private var hoverShowWork: DispatchWorkItem?
    var popoverIsShown: () -> Bool = { false }

    init(coordinator: Coordinator, settings: AppSettings) {
        self.coordinator = coordinator
        self.settings = settings
    }

    func install(on hosting: NSView, statusItem: NSStatusItem) {
        self.statusItem = statusItem
        let owner = HoverTrackingOwner()
        owner.onEntered = { [weak self] in
            guard let self else { return }
            self.hoverPointerInside = true
            if self.hoverPanel?.isVisible == true {
                self.showHoverPanel()
            } else {
                self.scheduleHoverPanel()
            }
        }
        owner.onExited = { [weak self] in
            guard let self else { return }
            self.hoverPointerInside = false
            self.hideHoverPanel()
        }
        hoverOwner = owner
        hosting.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: owner,
            userInfo: nil
        ))
    }

    func update() {
        // Native toolTip wraps or truncates past a fixed width; a custom
        // single-line panel sized to the full text avoids both.
        guard let button = statusItem?.button else { return }
        button.toolTip = nil
        let axText = [coordinator.state.track?.title, coordinator.state.track?.album, coordinator.state.track?.artist]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        button.setAccessibilityLabel(axText.isEmpty ? "MenuBarPlayer" : axText)
        guard statusItem?.isVisible == true, !popoverIsShown(),
              settings.showHoverTooltip, let track = coordinator.state.track else {
            hoverText = ""
            hideHoverPanel()
            return
        }
        var parts: [String] = []
        if settings.hoverShowSongTitle { parts.append(track.title) }
        if settings.hoverShowAlbum { parts.append(track.album) }
        if settings.hoverShowArtist { parts.append(track.artist) }
        hoverText = parts
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        if hoverPanel?.isVisible == true {
            if !hoverText.isEmpty { showHoverPanel() } else { hideHoverPanel() }
        } else if hoverPointerInside, !hoverText.isEmpty {
            scheduleHoverPanel()
        }
    }

    func clear() {
        hideHoverPanel()
        hoverText = ""
    }

    func itemHidden() {
        hoverPointerInside = false
        hoverText = ""
        hideHoverPanel()
    }

    func hideHoverPanel() {
        hoverShowWork?.cancel()
        hoverShowWork = nil
        hoverPanel?.orderOut(nil)
    }

    private func scheduleHoverPanel() {
        guard hoverPointerInside, statusItem?.isVisible == true, !hoverText.isEmpty,
              settings.showHoverTooltip, !popoverIsShown() else { return }
        hoverShowWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showHoverPanel() }
        hoverShowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func showHoverPanel() {
        guard let button = statusItem?.button, let window = button.window,
              statusItem?.isVisible == true, hoverPointerInside,
              !hoverText.isEmpty, !popoverIsShown(),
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
}
