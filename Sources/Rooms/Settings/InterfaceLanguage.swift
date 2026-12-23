import Foundation
import RoomsCore

enum InterfaceLanguage: String, CaseIterable {
    case english = "en"
    case portuguese = "pt-BR"

    static let preferenceKey = "interfaceLanguage"
    /// What you chose in Settings; until then, the Mac's own language.
    static let current = InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? system

    private static var system: InterfaceLanguage {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .portuguese : .english
    }

    var name: String {
        switch self {
        case .portuguese: "Português (Brasil)"
        case .english: "English"
        }
    }
}

func L(_ portuguese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    InterfaceLanguage.current == .english ? english() : portuguese()
}

extension LayoutKind {
    var localizedTitle: String {
        switch self {
        case .auto: L("Automático", "Automatic")
        case .focus: L("Principal à esquerda", "Main on the left")
        case .columns: L("Colunas", "Columns")
        case .rows: L("Em cima e embaixo", "Top and bottom")
        case .grid: L("Grade", "Grid")
        case .stack: L("Pilha", "Stack")
        case .mine: L("Meu layout", "My layout")
        case .saved: L("Como salvo", "As saved")
        }
    }
}
