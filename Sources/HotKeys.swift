// Shortcuts that work in any app, not only while the menu is open: ⌃⌥ plus the letter the menu shows.
// Uses Carbon's RegisterEventHotKey, which needs no Accessibility permission. A shortcut another app already
// owns is skipped (that app keeps it).
import AppKit
import Carbon

final class HotKeys {
    /// The modifiers of every global shortcut, as the menu shows them.
    static let modifiers: NSEvent.ModifierFlags = [.control, .option]

    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    // Virtual key codes for the letters used (ANSI layout positions; the same keys on most layouts).
    private static let codes: [Character: Int] = ["a": kVK_ANSI_A, "t": kVK_ANSI_T, "n": kVK_ANSI_N, "j": kVK_ANSI_J, "m": kVK_ANSI_M]

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            guard let event, let user else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let me = Unmanaged<HotKeys>.fromOpaque(user).takeUnretainedValue()
            DispatchQueue.main.async { me.actions[id.id]?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// ⌃⌥ + letter runs `action` from anywhere. False if the letter is unknown or the shortcut is taken.
    @discardableResult
    func register(_ letter: Character, _ action: @escaping () -> Void) -> Bool {
        guard let code = Self.codes[letter] else { return false }
        let n = UInt32(actions.count + 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey),
                                         EventHotKeyID(signature: OSType(0x41574B45), id: n),   // "AWKE"
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref); actions[n] = action
        return true
    }
}
