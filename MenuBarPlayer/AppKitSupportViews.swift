import AppKit
import Combine
import SwiftUI

/// Hosting view that intercepts mouseDown so AppKit can hit-test the
/// transport buttons: SwiftUI buttons inside a status item hosting view do
/// not reliably receive clicks.
final class StatusHostingView<Content: View>: NSHostingView<Content> {
    var onMouseDown: ((NSEvent) -> Void)?
    var onScrollWheel: ((NSEvent) -> Void)?
    var onAppearanceChange: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
    }
    override func scrollWheel(with event: NSEvent) {
        onScrollWheel?(event)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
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
        var candidate: NSView? = hit
        while let view = candidate {
            if view is NSPopUpButton { return hit }
            candidate = view.superview
        }
        if let hostingView, hit === hostingView || hit.isDescendant(of: hostingView) {
            return self
        }
        return hit
    }

    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    var onDragCancelled: (() -> Void)?
    var onEffectiveAppearanceChange: (() -> Void)?
    weak var hostingView: NSView?
    var trackDragLoop = false
    private var forwardingScroll = false

    override func scrollWheel(with event: NSEvent) {
        guard let hostingView, !forwardingScroll else {
            super.scrollWheel(with: event)
            return
        }
        forwardingScroll = true
        let local = hostingView.convert(event.locationInWindow, from: nil)
        if let hit = hostingView.hitTest(local) {
            var candidate: NSView? = hit
            var scrollView: NSScrollView?
            while let view = candidate {
                if let found = view as? NSScrollView {
                    scrollView = found
                    break
                }
                candidate = view.superview
            }
            if let scrollView {
                scrollView.scrollWheel(with: event)
            } else {
                hit.scrollWheel(with: event)
            }
        } else {
            hostingView.scrollWheel(with: event)
        }
        forwardingScroll = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onEffectiveAppearanceChange?()
    }

    override var fittingSize: NSSize { hostingView?.fittingSize ?? super.fittingSize }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
        guard trackDragLoop, let window else { return }
        var iterations = 0
        var finished = false
        var idleDeadline = Date().addingTimeInterval(2)
        while iterations < 600, window.isVisible, Date() < idleDeadline {
            iterations += 1
            let ev = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true)
                ?? window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.05), inMode: .eventTracking, dequeue: true)
            guard let ev else { continue }
            idleDeadline = Date().addingTimeInterval(2)
            if ev.type == .leftMouseUp {
                onMouseUp?(ev)
                finished = true
                break
            }
            onMouseDragged?(ev)
        }
        trackDragLoop = false
        // Leaving after an idle stretch is not a cancel: normal event
        // dispatch continues the drag. Only a hidden window drops it.
        if !finished, !window.isVisible { onDragCancelled?() }
    }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }
}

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
    @Published var pressedControl: TransportControl?
    var seekHoldUntil = Date.distantPast
    var preMute: Double?
    var volumeHoldUntil = Date.distantPast
    private var pressGeneration = 0

    func flashPressed(_ control: TransportControl) {
        pressedControl = control
        pressGeneration += 1
        let generation = pressGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard let self, self.pressGeneration == generation else { return }
            self.pressedControl = nil
        }
    }
}
