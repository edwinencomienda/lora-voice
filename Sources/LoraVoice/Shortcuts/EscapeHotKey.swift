import AppKit
import Carbon

/// 'LVes' — tags our Escape hot key so the handler ignores any other registered hot keys.
private let escapeHotKeySignature: OSType = 0x4C56_6573

/// Registers Escape as a Carbon hot key while a dictation is active.
///
/// While a password field is focused, macOS Secure Event Input hides key presses from
/// event taps, so HotKeyManager never sees Escape. Registered hot keys are still delivered
/// (only the exact registered combo, never other typing), so Escape can still cancel. It's
/// registered only during dictation so Escape works normally in other apps the rest of the time.
@MainActor
final class EscapeHotKey {
    private let onPress: () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    var isRegistered: Bool { hotKeyRef != nil }

    func register() {
        guard hotKeyRef == nil else { return }
        installHandlerIfNeeded()
        let hotKeyID = EventHotKeyID(signature: escapeHotKeySignature, id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Escape), 0, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
        } else {
            NSLog("[Lora Voice] Couldn't register Escape hot key (status \(status))")
        }
    }

    func unregister() {
        guard let hotKeyRef else { return }
        UnregisterEventHotKey(hotKeyRef)
        self.hotKeyRef = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == escapeHotKeySignature else {
                return OSStatus(eventNotHandledErr)
            }
            let hotKey = Unmanaged<EscapeHotKey>.fromOpaque(userData).takeUnretainedValue()
            // Carbon dispatches application hot-key events on the main thread.
            MainActor.assumeIsolated { hotKey.onPress() }
            return noErr
        }, 1, &eventType, userData, &handlerRef)
        if status != noErr {
            NSLog("[Lora Voice] Couldn't install Escape hot key handler (status \(status))")
        }
    }
}
