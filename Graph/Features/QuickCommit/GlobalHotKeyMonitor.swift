import AppKit
import Carbon.HIToolbox
import Foundation

/// Registers a system-wide keyboard shortcut via Carbon's `RegisterEventHotKey`.
/// Unlike `NSEvent.addGlobalMonitorForEvents`, Carbon hotkeys require no Accessibility permission
/// and remain reliable across ad-hoc signed development builds.
@MainActor
final class GlobalHotKeyMonitor {
    private static let signature: OSType = 0x4752_5143 // "GRQC"
    private static let hotKeyIDValue: UInt32 = 1

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?
    private(set) var registeredShortcut: GlobalShortcut?

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    @discardableResult
    func register(_ shortcut: GlobalShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        guard shortcut.isValidGlobalShortcut else { return false }

        self.onTrigger = onTrigger
        installEventHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let ref else {
            return false
        }
        hotKeyRef = ref
        registeredShortcut = shortcut
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        registeredShortcut = nil
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr,
                      hotKeyID.signature == GlobalHotKeyMonitor.signature,
                      hotKeyID.id == GlobalHotKeyMonitor.hotKeyIDValue else {
                    return OSStatus(eventNotHandledErr)
                }
                let monitor = Unmanaged<GlobalHotKeyMonitor>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        monitor.onTrigger?()
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &handler
        )
        if status == noErr {
            eventHandlerRef = handler
        }
    }
}

extension GlobalShortcut {
    /// Converts a key-down `NSEvent` into a `GlobalShortcut` when it uses supported modifiers.
    static func from(event: NSEvent) -> GlobalShortcut? {
        // Ignore bare modifier keys (Command, Option, Control, Shift, Caps Lock, Fn).
        let modifierOnlyKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard !modifierOnlyKeyCodes.contains(event.keyCode) else { return nil }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= CarbonModifier.command }
        if flags.contains(.shift)   { carbon |= CarbonModifier.shift }
        if flags.contains(.option)  { carbon |= CarbonModifier.option }
        if flags.contains(.control) { carbon |= CarbonModifier.control }

        let candidate = GlobalShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
        return candidate.isValidGlobalShortcut ? candidate : nil
    }
}
