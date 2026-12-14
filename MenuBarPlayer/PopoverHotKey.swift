import AppKit
import Carbon

/// Global popover shortcut via Carbon RegisterEventHotKey: no Accessibility
/// permission needed, unlike an NSEvent global monitor. One hotkey only.
final class PopoverHotKey {
    var onPress: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var installed = false

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        return modifiers
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        let spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<PopoverHotKey>.fromOpaque(userData).takeUnretainedValue()
            manager.onPress?()
            return noErr
        }
        var ref: EventHandlerRef?
        let status = withUnsafePointer(to: spec) { specPtr in
            InstallEventHandler(GetEventDispatcherTarget(), handler, 1, specPtr, Unmanaged.passUnretained(self).toOpaque(), &ref)
        }
        if status == noErr {
            handlerRef = ref
        } else {
            installed = false
        }
    }

    @discardableResult
    func register(keyCode: UInt32, carbonModifiers: UInt32) -> Bool {
        installHandlerIfNeeded()
        unregisterHotKeyOnly()
        guard installed else { return false }
        let id = EventHotKeyID(signature: OSType(0x4D42_5048), id: 1) // 'MBPH'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, carbonModifiers, id, GetEventDispatcherTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            return true
        }
        return false
    }

    private func unregisterHotKeyOnly() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    func unregister() {
        unregisterHotKeyOnly()
    }

    func shutdown() {
        unregisterHotKeyOnly()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        installed = false
    }
}