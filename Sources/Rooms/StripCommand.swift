import AppKit
import Carbon.HIToolbox
import RoomsCore

/// Everything the keyboard and the menu can do to the strip.
enum StripCommand: Equatable {
    case focusLeft, focusRight, focusUp, focusDown, focusFirst, focusLast
    case moveLeft, moveRight
    case cycleWidth, cycleWidthBack, fullWidth, center
    case stack, unstack, tabs, float, nextDisplay
    case layout(ScrollStrip.Pattern)
    /// Counted from 1.
    case column(Int)
    case share(Double)

    /// The commands with a key of their own, in the order Settings lists them.
    static let withKeys: [StripCommand] = [
        .focusLeft, .focusRight, .focusUp, .focusDown, .focusFirst, .focusLast,
        .moveLeft, .moveRight, .nextDisplay,
        .cycleWidth, .cycleWidthBack, .fullWidth, .center,
        .stack, .unstack, .tabs, .float,
    ] + ScrollStrip.Pattern.allCases.map(StripCommand.layout)

    /// Its name in Plano's settings.
    var id: String {
        switch self {
        case .focusLeft: "focus-left"
        case .focusRight: "focus-right"
        case .focusUp: "focus-up"
        case .focusDown: "focus-down"
        case .focusFirst: "focus-first"
        case .focusLast: "focus-last"
        case .moveLeft: "move-left"
        case .moveRight: "move-right"
        case .cycleWidth: "cycle-width"
        case .cycleWidthBack: "cycle-width-back"
        case .fullWidth: "full-width"
        case .center: "center"
        case .stack: "stack"
        case .unstack: "unstack"
        case .tabs: "tabs"
        case .float: "float"
        case .nextDisplay: "next-display"
        case .layout(let pattern):
            switch pattern {
            case .two: "layout-2"
            case .three: "layout-3"
            case .twoPlusOne: "layout-2-1"
            case .onePlusTwo: "layout-1-2"
            case .four: "layout-4"
            case .five: "layout-5"
            case .six: "layout-6"
            case .chain: "layout-chain"
            }
        case .column(let n): "column-\(n)"
        case .share(let share): "width-\(Int((share * 100).rounded()))"
        }
    }

    init?(id: String) {
        if let known = Self.withKeys.first(where: { $0.id == id }) { self = known; return }
        if id.hasPrefix("column-"), let n = Int(id.dropFirst(7)), (1...99).contains(n) { self = .column(n); return }
        if id.hasPrefix("width-"), let percent = Int(id.dropFirst(6)), (10...100).contains(percent) {
            let wanted = Double(percent) / 100
            self = .share(ScrollStrip.shares.first { abs($0 - wanted) < 0.01 } ?? wanted)
            return
        }
        return nil
    }

    var title: String {
        switch self {
        case .focusLeft: L("Ir para a coluna da esquerda", "Focus the column on the left")
        case .focusRight: L("Ir para a coluna da direita", "Focus the column on the right")
        case .focusUp: L("Janela de cima na pilha", "Window above in the stack")
        case .focusDown: L("Janela de baixo na pilha", "Window below in the stack")
        case .focusFirst: L("Ir para a primeira coluna", "Focus the first column")
        case .focusLast: L("Ir para a última coluna", "Focus the last column")
        case .moveLeft: L("Mover a coluna para a esquerda", "Move the column left")
        case .moveRight: L("Mover a coluna para a direita", "Move the column right")
        case .cycleWidth: L("Próxima largura", "Next width")
        case .cycleWidthBack: L("Largura anterior", "Previous width")
        case .fullWidth: L("Largura toda, e de volta", "Full width, and back")
        case .center: L("Centralizar a coluna", "Center the column")
        case .stack: L("Empilhar na coluna ao lado", "Stack into the next column")
        case .unstack: L("Tirar da pilha", "Take out of the stack")
        case .tabs: L("Mostrar a pilha em abas", "Show the stack as tabs")
        case .float: L("Soltar da faixa, e de volta", "Float off the strip, and back")
        case .nextDisplay: L("Mandar para o próximo monitor", "Send to the next display")
        case .layout(let pattern): pattern.localizedTitle
        case .column(let n): L("Ir para a coluna \(n)", "Focus column \(n)")
        case .share(let share): StripCommand.widthTitle(share)
        }
    }

    static func widthTitle(_ share: Double) -> String {
        switch Int((share * 100).rounded()) {
        case 25: L("Um quarto", "One quarter")
        case 33: L("Um terço", "One third")
        case 50: L("Metade", "Half")
        case 67: L("Dois terços", "Two thirds")
        case 75: L("Três quartos", "Three quarters")
        case 100: L("Largura toda", "Full width")
        default: "\(Int((share * 100).rounded()))%"
        }
    }

    // MARK: Keys

    var defaultShortcut: Shortcut {
        let co = controlKey | optionKey, shift = co | shiftKey, command = co | cmdKey, cc = controlKey | cmdKey
        func key(_ code: Int, _ modifiers: Int, _ label: String, _ menuKey: String) -> Shortcut {
            let symbols = (modifiers & controlKey != 0 ? "⌃" : "") + (modifiers & optionKey != 0 ? "⌥" : "")
                + (modifiers & shiftKey != 0 ? "⇧" : "") + (modifiers & cmdKey != 0 ? "⌘" : "")
            return Shortcut(id: "strip", keyCode: UInt32(code), modifiers: UInt32(modifiers), label: symbols + " " + label, menuKey: menuKey)
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(code)!) }
        let left = arrow(NSLeftArrowFunctionKey), right = arrow(NSRightArrowFunctionKey)
        return switch self {
        case .focusLeft: key(kVK_LeftArrow, co, "←", left)
        case .focusRight: key(kVK_RightArrow, co, "→", right)
        case .focusUp: key(kVK_UpArrow, co, "↑", arrow(NSUpArrowFunctionKey))
        case .focusDown: key(kVK_DownArrow, co, "↓", arrow(NSDownArrowFunctionKey))
        case .focusFirst: key(kVK_LeftArrow, command, "←", left)
        case .focusLast: key(kVK_RightArrow, command, "→", right)
        case .moveLeft: key(kVK_LeftArrow, shift, "←", left)
        case .moveRight: key(kVK_RightArrow, shift, "→", right)
        case .cycleWidth: key(kVK_ANSI_R, co, "R", "r")
        case .cycleWidthBack: key(kVK_ANSI_R, shift, "R", "r")
        case .fullWidth: key(kVK_ANSI_F, co, "F", "f")
        case .center: key(kVK_ANSI_C, co, "C", "c")
        case .stack: key(kVK_ANSI_S, co, "S", "s")
        case .unstack: key(kVK_ANSI_S, shift, "S", "s")
        case .tabs: key(kVK_ANSI_T, co, "T", "t")
        case .float: key(kVK_ANSI_L, co, "L", "l")
        case .nextDisplay: key(kVK_ANSI_N, co, "N", "n")
        case .layout(let pattern):
            switch pattern {
            case .two: key(kVK_ANSI_2, cc, "2", "2")
            case .three: key(kVK_ANSI_3, cc, "3", "3")
            case .twoPlusOne: key(kVK_LeftArrow, cc, "←", left)
            case .onePlusTwo: key(kVK_RightArrow, cc, "→", right)
            case .four: key(kVK_ANSI_4, cc, "4", "4")
            case .five: key(kVK_ANSI_5, cc, "5", "5")
            case .six: key(kVK_ANSI_6, cc, "6", "6")
            case .chain: key(kVK_ANSI_1, cc, "1", "1")
            }
        case .column(let n): Shortcut(id: "strip", keyCode: Shortcut.room(n).keyCode, modifiers: UInt32(shift), label: "⌃⌥⇧ \(n)", menuKey: "\(n)")
        case .share: Shortcut(id: "strip", keyCode: 0, modifiers: 0, label: "")
        }
    }

    private static let storage = "stripShortcuts"

    /// The key in use: yours, the default, or none when you cleared it.
    @MainActor var shortcut: Shortcut? {
        guard let own = UserDefaults.standard.dictionary(forKey: Self.storage)?[id] as? [String: Any] else { return defaultShortcut }
        return own.isEmpty ? nil : Shortcut(stored: own) ?? defaultShortcut
    }

    /// Nil clears the key.
    @MainActor func setShortcut(_ shortcut: Shortcut?) {
        var all = UserDefaults.standard.dictionary(forKey: Self.storage) ?? [:]
        all[id] = shortcut?.stored ?? [String: Any]()
        UserDefaults.standard.set(all, forKey: Self.storage)
    }

    @MainActor static func resetShortcuts() { UserDefaults.standard.removeObject(forKey: storage) }

    /// Every key to register while the strip is on.
    @MainActor static var bindings: [(command: StripCommand, shortcut: Shortcut)] {
        withKeys.compactMap { command in command.shortcut.map { (command, $0) } }
            + (1...9).map { (.column($0), StripCommand.column($0).defaultShortcut) }
    }
}

extension ScrollStrip.Pattern {
    var localizedTitle: String {
        switch self {
        case .two: L("Duas lado a lado", "Two side by side")
        case .three: L("Três lado a lado", "Three in a row")
        case .twoPlusOne: L("Duas empilhadas e uma alta", "Two stacked, then one tall")
        case .onePlusTwo: L("Uma alta e duas empilhadas", "One tall, then two stacked")
        case .four: L("Quatro, duas em cada coluna", "Four, two in each column")
        case .five: L("Cinco, uma alta e quatro", "Five, one tall and four")
        case .six: L("Seis, duas em cada coluna", "Six, two in each column")
        case .chain: L("Uma por coluna, na largura de cada uma", "One per column, each at its own width")
        }
    }
}
