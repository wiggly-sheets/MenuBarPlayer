import AppKit
import Carbon

/// Global shortcuts via Carbon RegisterEventHotKey: no Accessibility
/// permission needed, unlike an NSEvent global monitor. Multiple
/// hotkeys keyed by id; the handler dispatches on EventHotKeyID.
final class PopoverHotKey {
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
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
        let handler: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<PopoverHotKey>.fromOpaque(userData).takeUnretainedValue()
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            manager.actions[hkID.id]?()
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
    func register(id: UInt32, keyCode: UInt32, carbonModifiers: UInt32, onPress: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()
        unregister(id: id)
        guard installed else { return false }
        let hkID = EventHotKeyID(signature: OSType(0x4D42_5048), id: id) // 'MBPH'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, carbonModifiers, hkID, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        actions[id] = onPress
        return true
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        actions[id] = nil
    }

    func shutdown() {
        for id in Array(refs.keys) {
            unregister(id: id)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        installed = false
    }
}
