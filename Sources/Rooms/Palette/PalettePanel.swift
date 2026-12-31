import AppKit

/// A floating panel that takes keystrokes without activating Rooms, so the app you
/// were in keeps its menu bar and focus returns to it when the panel closes.
final class PalettePanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 80),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
    }

    var onModifierChange: ((NSEvent.ModifierFlags) -> Void)?
    var onShortcutArrow: ((NSEvent) -> Bool)?

    /// ⌘1…⌘9: give the selected room that direct key.
    var onCommandDigit: ((Int) -> Void)?
    /// ⌘S: remember the selected room's current arrangement.
    var onCommandS: (() -> Void)?
    var onCommandT: (() -> Void)?
    /// ⌥1…⌥9: leave that window of the desk out, or bring it back. False: not handled.
    var onOptionDigit: ((Int) -> Bool)?
    /// ⌘⌫: delete the selected room. False: not handled, so it clears the field as usual.
    var onCommandDelete: (() -> Bool)?
    /// ⌘Z: bring back the room just deleted.
    var onCommandZ: (() -> Void)?

    /// The panel came up or went away.
    var onVisibilityChange: (() -> Void)?

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        onVisibilityChange?()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        onVisibilityChange?()
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onModifierChange?(event.modifierFlags) }
        if event.type == .keyDown, onShortcutArrow?(event) == true { return }
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option,
           let c = event.charactersIgnoringModifiers, let n = Int(c), (1...9).contains(n), onOptionDigit?(n) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let c = event.charactersIgnoringModifiers, let n = Int(c), (1...9).contains(n) {
            onCommandDigit?(n)
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.keyCode == 51, // ⌫
           onCommandDelete?() == true {
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "z",
           let onCommandZ, !(firstResponder is NSTextView && (firstResponder as? NSTextView)?.undoManager?.canUndo == true) {
            onCommandZ()
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "s" {
            onCommandS?()
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "t" {
            onCommandT?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override var canBecomeMain: Bool { false }
}
