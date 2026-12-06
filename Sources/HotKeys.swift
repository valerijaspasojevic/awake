// Shortcuts that work in any app, not only while the menu is open. Each action has a default (⌃⌥ and a letter)
// that you can change or clear under Keyboard Shortcuts…. Uses Carbon's RegisterEventHotKey, which needs no
// Accessibility permission. A shortcut another app already owns is skipped (that app keeps it).
import AppKit
import Carbon
import SwiftUI

/// A key plus modifiers. `key` is what the menu shows next to the item ("t"); empty for keys the menu can't show.
struct Shortcut: Codable, Equatable {
    var code: Int
    var modifiers: UInt   // NSEvent.ModifierFlags raw value: control, option, command, shift
    var key: String

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers).intersection([.control, .option, .command, .shift]) }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// "⌃⌥T"
    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + (Self.names[code] ?? key.uppercased())
    }

    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// From a key press while recording. Nil without ⌃, ⌥ or ⌘ (a plain letter would stop you typing it anywhere).
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection([.control, .option, .command, .shift])
        let isFKey = (kVK_F1...kVK_F20).contains(Int(event.keyCode))
        guard !f.intersection([.control, .option, .command]).isEmpty || isFKey else { return nil }
        code = Int(event.keyCode); modifiers = f.rawValue
        let c = event.charactersIgnoringModifiers?.lowercased() ?? ""
        key = c.count == 1 && c.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0xF700 }) ? c : ""
    }
    init(code: Int, modifiers: NSEvent.ModifierFlags, key: String) { self.code = code; self.modifiers = modifiers.rawValue; self.key = key }
}

/// The actions that can have a shortcut, with their defaults.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case keepAwake, todo, scratchpad, agentMap, jiggle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keepAwake: "Keep Awake"
        case .todo: "To-Do"
        case .scratchpad: "Scratchpad"
        case .agentMap: "Agent Map"
        case .jiggle: "Jiggle Mouse"
        }
    }
    var defaultShortcut: Shortcut {
        let (code, key): (Int, String) = switch self {
        case .keepAwake: (kVK_ANSI_A, "a")
        case .todo: (kVK_ANSI_T, "t")
        case .scratchpad: (kVK_ANSI_N, "n")
        case .agentMap: (kVK_ANSI_M, "m")
        case .jiggle: (kVK_ANSI_J, "j")
        }
        return Shortcut(code: code, modifiers: [.control, .option], key: key)
    }
}

/// Your shortcuts, kept in Awake's preferences. A cleared shortcut is stored as such, so it stays off.
enum Shortcuts {
    private static let defaultsKey = "shortcuts"
    private static var stored: [String: Shortcut?] {
        guard let d = UserDefaults.standard.data(forKey: defaultsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Shortcut?].self, from: d)) ?? [:]
    }
    static func get(_ a: ShortcutAction) -> Shortcut? {
        if let s = stored[a.rawValue] { return s }   // set, or cleared (nil)
        return a.defaultShortcut
    }
    static func set(_ a: ShortcutAction, _ s: Shortcut?) {
        var all = stored
        all[a.rawValue] = .some(s)
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: defaultsKey) }
    }
    static func reset() { UserDefaults.standard.removeObject(forKey: defaultsKey) }
}

final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var next: UInt32 = 1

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

    /// The shortcut runs `action` from anywhere. False if another app already has it.
    @discardableResult
    func register(_ s: Shortcut, _ action: @escaping () -> Void) -> Bool {
        let n = next; next += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(s.code), s.carbonModifiers, EventHotKeyID(signature: OSType(0x41574B45), id: n),   // "AWKE"
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref); actions[n] = action
        return true
    }

    func unregisterAll() {
        for r in refs { UnregisterEventHotKey(r) }
        refs = []; actions = [:]
    }
}

// MARK: Keyboard Shortcuts window

final class ShortcutsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    /// Called after a change, and with `paused` while a shortcut is being recorded (so the old one doesn't fire).
    var onChange: () -> Void = {}
    var onRecording: (Bool) -> Void = { _ in }

    func show() {
        if let window { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); return }
        let view = ShortcutsView(onChange: { [weak self] in self?.onChange() }, onRecording: { [weak self] in self?.onRecording($0) })
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Keyboard Shortcuts"
        w.contentView = NSHostingView(rootView: view)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
        DockPresence.claim(self)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onRecording(false)
        window = nil
        DockPresence.release(self)
    }
}

private struct ShortcutsView: View {
    var onChange: () -> Void
    var onRecording: (Bool) -> Void
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?
    @State private var version = 0   // redraw after a change

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("These work from any app. Click a shortcut and press the new keys, with ⌃, ⌥ or ⌘. Delete clears it, Esc cancels.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(ShortcutAction.allCases) { a in
                    HStack {
                        Text(a.title)
                        Spacer()
                        Button(action: { start(a) }) {
                            Text(recording == a ? "Type shortcut…" : (Shortcuts.get(a)?.display ?? "None"))
                                .monospaced()
                                .frame(minWidth: 120)
                                .foregroundStyle(recording == a ? Color.accentColor : (Shortcuts.get(a) == nil ? .secondary : .primary))
                        }
                    }
                }
            }
            .id(version)
            HStack {
                Spacer()
                Button("Reset to Defaults") { stop(); Shortcuts.reset(); version += 1; onChange() }
            }
        }
        .padding(20)
        .frame(width: 380)
        .onDisappear { stop() }
    }

    private func start(_ a: ShortcutAction) {
        stop()
        recording = a
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let current = recording else { return e }
            switch Int(e.keyCode) {
            case kVK_Escape: stop(); return nil
            case kVK_Delete, kVK_ForwardDelete:
                Shortcuts.set(current, nil); stop(); version += 1; onChange(); return nil
            default:
                guard let s = Shortcut(event: e) else { NSSound.beep(); return nil }
                // One shortcut per action: take it away from another action that had it.
                for other in ShortcutAction.allCases where other != current && Shortcuts.get(other) == s { Shortcuts.set(other, nil) }
                Shortcuts.set(current, s); stop(); version += 1; onChange(); return nil
            }
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording != nil { recording = nil; onRecording(false) }
    }
}
