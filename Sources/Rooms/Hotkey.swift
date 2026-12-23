import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut. Carbon hot keys need no permission prompt.
struct Shortcut: Equatable, Sendable {
    let id: String
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String
    /// The key as a menu shows it ("o"); empty when it has no character.
    var menuKey: String = ""

    /// The same keys are the same shortcut, whatever it's called.
    static func == (a: Shortcut, b: Shortcut) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }

    var flags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        return flags
    }

    var stored: [String: Any] { ["keyCode": Int(keyCode), "modifiers": Int(modifiers), "label": label, "menuKey": menuKey] }

    /// ⌃⌥1…9 always belong to the saved spaces.
    var isRoomKey: Bool { (1...9).contains { Shortcut.room($0) == self } }

    static let optionSpace = Shortcut(id: "option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "⌥ Space")
    static let controlOptionSpace = Shortcut(id: "control-option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ Space")
    static let controlOptionR = Shortcut(id: "control-option-r", keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ R")

    static let controlOptionP = Shortcut(id: "control-option-p", keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ P")
    /// Arranges the desk with the layout chosen for that many windows.
    static let arrangeDefault = Shortcut(id: "arrange", keyCode: UInt32(kVK_ANSI_O), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ O", menuKey: "o")
    /// Turns the scrolling strip on and off.
    static let stripToggle = Shortcut(id: "strip-toggle", keyCode: UInt32(kVK_ANSI_0), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥ 0", menuKey: "0")
    static let all = [controlOptionP, optionSpace, controlOptionSpace, controlOptionR]
    static func named(_ id: String?) -> Shortcut { all.first { $0.id == id } ?? controlOptionP }

    /// ⌃⌥1 … ⌃⌥9: straight into a room.
    static func room(_ n: Int) -> Shortcut {
        let codes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        return Shortcut(id: "room-\(n)", keyCode: UInt32(codes[n - 1]), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥\(n)")
    }
}

extension Shortcut {
    /// A shortcut pressed in Settings: any key held with ⌃, ⌥ or ⌘.
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String) {
        let held = flags.intersection([.control, .option, .command, .shift])
        guard !held.intersection([.control, .option, .command]).isEmpty else { return nil }
        var carbon: UInt32 = 0
        var symbols = ""
        if held.contains(.control) { carbon |= UInt32(controlKey); symbols += "⌃" }
        if held.contains(.option) { carbon |= UInt32(optionKey); symbols += "⌥" }
        if held.contains(.shift) { carbon |= UInt32(shiftKey); symbols += "⇧" }
        if held.contains(.command) { carbon |= UInt32(cmdKey); symbols += "⌘" }
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let code = Int(keyCode)
        let character = characters.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = named[code] ?? (character.isEmpty ? nil : character.uppercased()) else { return nil }
        self.init(id: "custom", keyCode: UInt32(code), modifiers: carbon, label: symbols + " " + name,
                  menuKey: code == kVK_Space ? " " : named[code] == nil ? character.lowercased() : "")
    }

    /// What Settings saved, and how it's saved.
    init?(stored: [String: Any]?) {
        guard let stored, let code = stored["keyCode"] as? Int, let modifiers = stored["modifiers"] as? Int,
              let label = stored["label"] as? String else { return nil }
        self.init(id: "custom", keyCode: UInt32(code), modifiers: UInt32(modifiers), label: label, menuKey: stored["menuKey"] as? String ?? "")
    }
}

@MainActor
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    /// The palette shortcut.
    var onPress: (() -> Void)?
    /// The arrange shortcut (⌃⌥O unless changed in Settings).
    var onArrangeKey: (() -> Void)?
    private(set) var currentArrange: Shortcut?
    private var arrangeRef: EventHotKeyRef?
    /// ⌃⌥1…9, with the digit.
    var onRoomKey: ((Int) -> Void)?
    /// Snapping keys, with their index in the list given to `registerSnapKeys`.
    var onSnapKey: ((Int) -> Void)?
    private var snapRefs: [EventHotKeyRef] = []
    /// The scrolling strip: its switch, and its keys while it's on (index in the list
    /// given to `registerStripKeys`).
    var onStripToggle: (() -> Void)?
    var onStripKey: ((Int) -> Void)?
    private var stripToggleRef: EventHotKeyRef?
    private var stripRefs: [EventHotKeyRef] = []
    private var stripKeys: [Shortcut] = []
    private(set) var current: Shortcut?

    private var paletteRef: EventHotKeyRef?
    private var roomRefs: [Int: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private static let signature = OSType(0x504C_414E) // 'PLAN'

    /// Returns false when macOS refuses the shortcut (usually another app owns it).
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        if let paletteRef { UnregisterEventHotKey(paletteRef) }
        paletteRef = nil
        current = nil
        guard let ref = add(shortcut, id: 1) else { return false }
        paletteRef = ref
        current = shortcut
        return true
    }

    /// Registers the arrange shortcut; false when macOS refuses it.
    @discardableResult
    func registerArrangeKey(_ shortcut: Shortcut) -> Bool {
        if let arrangeRef { UnregisterEventHotKey(arrangeRef) }
        arrangeRef = nil
        currentArrange = nil
        guard let ref = add(shortcut, id: 2) else { return false }
        arrangeRef = ref
        currentArrange = shortcut
        return true
    }

    /// While a shortcut is being recorded in Settings, the two shortcuts that can be
    /// changed are let go, so pressing the current one records it instead of firing it.
    func suspendForRecording() {
        if let paletteRef { UnregisterEventHotKey(paletteRef) }
        if let arrangeRef { UnregisterEventHotKey(arrangeRef) }
        paletteRef = nil
        arrangeRef = nil
        if let stripToggleRef { UnregisterEventHotKey(stripToggleRef) }
        stripToggleRef = nil
        stripRefs.forEach { UnregisterEventHotKey($0) }
        stripRefs = []
    }

    func resumeAfterRecording() {
        if paletteRef == nil, let current { paletteRef = add(current, id: 1) }
        if arrangeRef == nil, let currentArrange { arrangeRef = add(currentArrange, id: 2) }
        if stripToggleRef == nil { stripToggleRef = add(.stripToggle, id: 3) }
        if stripRefs.isEmpty { registerStripKeys(stripKeys) }
    }

    /// Registers ⌃⌥n for each digit given; returns the digits macOS refused.
    @discardableResult
    func registerRoomKeys(_ digits: [Int]) -> [Int] {
        roomRefs.values.forEach { UnregisterEventHotKey($0) }
        roomRefs = [:]
        var refused: [Int] = []
        for n in digits where (1...9).contains(n) {
            if let ref = add(.room(n), id: UInt32(100 + n)) { roomRefs[n] = ref } else { refused.append(n) }
        }
        return refused
    }

    /// Registers the snapping keys (or none); returns the labels macOS refused.
    @discardableResult
    func registerSnapKeys(_ shortcuts: [Shortcut]) -> [String] {
        snapRefs.forEach { UnregisterEventHotKey($0) }
        snapRefs = []
        var refused: [String] = []
        for (i, s) in shortcuts.enumerated() {
            if let ref = add(s, id: UInt32(200 + i)) { snapRefs.append(ref) } else { refused.append(s.label) }
        }
        return refused
    }

    func registerStripToggle() {
        if stripToggleRef == nil { stripToggleRef = add(.stripToggle, id: 3) }
    }

    /// Registers the strip's keys (or none); returns the labels macOS refused.
    @discardableResult
    func registerStripKeys(_ shortcuts: [Shortcut]) -> [String] {
        stripRefs.forEach { UnregisterEventHotKey($0) }
        stripRefs = []
        stripKeys = shortcuts
        var refused: [String] = []
        for (i, s) in shortcuts.enumerated() {
            if let ref = add(s, id: UInt32(300 + i)) { stripRefs.append(ref) } else { refused.append(s.label) }
        }
        return refused
    }

    private func add(_ shortcut: Shortcut, id: UInt32) -> EventHotKeyRef? {
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            Log.file("Shortcut \(shortcut.label) refused by macOS (\(status)); another app may own it")
            return nil
        }
        return ref
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Carbon delivers hot key events on the main thread.
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &key)
            let id = key.id
            MainActor.assumeIsolated {
                if id == 1 { HotkeyCenter.shared.onPress?() }
                else if id == 2 { HotkeyCenter.shared.onArrangeKey?() }
                else if id == 3 { HotkeyCenter.shared.onStripToggle?() }
                else if (300...399).contains(id) { HotkeyCenter.shared.onStripKey?(Int(id) - 300) }
                else if (101...109).contains(id) { HotkeyCenter.shared.onRoomKey?(Int(id) - 100) }
                else if (200...299).contains(id) { HotkeyCenter.shared.onSnapKey?(Int(id) - 200) }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
