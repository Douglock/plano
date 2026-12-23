import AppKit
import RoomsCore

@MainActor
final class SettingsWindow {
    struct State {
        let language: InterfaceLanguage
        let opensAtLogin: Bool
        let showsInDock: Bool
        let showsSpaceName: Bool
        let shortcut: Shortcut
        let arrangeShortcut: Shortcut
        /// For 2, 3, and 4 or more windows.
        let defaultLayouts: [LayoutKind]
        let automaticTiling: Bool
        let snapKeys: Bool
        let respectsStageManager: Bool
    }

    enum Change {
        case language(InterfaceLanguage), login(Bool), dock(Bool), spaceName(Bool), shortcut(Shortcut), arrangeShortcut(Shortcut), recording(Bool), defaultLayout(Int, LayoutKind), tiling(Bool), snapKeys(Bool), stageManager(Bool)
    }

    var onChange: (Change) -> Void = { _ in }
    private var window: NSWindow?
    private let language = NSPopUpButton()
    private let placement = NSPopUpButton()
    private let menuName = NSButton(checkboxWithTitle: L("Mostrar nome do espaço na barra", "Show the space name in the menu bar"), target: nil, action: nil)
    private let shortcut = ShortcutRecorder()
    private let arrangeShortcut = ShortcutRecorder()
    private let login = NSButton(checkboxWithTitle: L("Abrir o Plano ao iniciar a sessão", "Open Plano at login"), target: nil, action: nil)
    /// What ⌃⌥O does with 2, 3, and 4 or more windows.
    private let layoutPickers = [NSPopUpButton(), NSPopUpButton(), NSPopUpButton()]
    private static let layoutChoices: [[LayoutKind]] = [[.columns, .rows], [.focus, .columns, .rows], [.grid, .focus, .columns]]
    private let tile = NSButton(checkboxWithTitle: L("Mosaico automático", "Automatic Tiling"), target: nil, action: nil)
    private let snap = NSButton(checkboxWithTitle: L("Atalhos para ajustar janelas", "Window arrangement shortcuts"), target: nil, action: nil)
    private let stage = NSButton(checkboxWithTitle: L("Deixar livre a faixa do Organizador de Palco", "Keep the Stage Manager strip uncovered"), target: nil, action: nil)

    func show(_ state: State) {
        let existing = window
        let window = existing ?? build()
        self.window = window
        refresh(state)
        if existing == nil { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func refresh(_ state: State) {
        guard window != nil else { return }
        language.selectItem(at: InterfaceLanguage.allCases.firstIndex(of: state.language) ?? 0)
        placement.selectItem(at: state.showsInDock ? 1 : 0)
        menuName.state = state.showsSpaceName ? .on : .off
        login.state = state.opensAtLogin ? .on : .off
        shortcut.shortcut = state.shortcut
        arrangeShortcut.shortcut = state.arrangeShortcut
        for (i, picker) in layoutPickers.enumerated() where state.defaultLayouts.indices.contains(i) {
            picker.selectItem(at: Self.layoutChoices[i].firstIndex(of: state.defaultLayouts[i]) ?? 0)
        }
        tile.state = state.automaticTiling ? .on : .off
        snap.state = state.snapKeys ? .on : .off
        stage.state = state.respectsStageManager ? .on : .off
    }

    private func build() -> NSWindow {
        language.addItems(withTitles: InterfaceLanguage.allCases.map(\.name))
        placement.addItems(withTitles: [L("Só barra de menus", "Menu bar only"), L("Barra de menus e Dock", "Menu bar and Dock")])
        shortcut.onRecord = { [weak self] in self?.onChange(.shortcut($0)) }
        arrangeShortcut.onRecord = { [weak self] in self?.onChange(.arrangeShortcut($0)) }
        for recorder in [shortcut, arrangeShortcut] {
            recorder.onRecordingChange = { [weak self] in self?.onChange(.recording($0)) }
        }
        for (i, picker) in layoutPickers.enumerated() {
            picker.addItems(withTitles: Self.layoutChoices[i].map { kind in
                i == 0 && kind == .columns ? L("Lado a lado", "Side by side") : kind.localizedTitle
            })
        }
        for control in [language, placement, menuName, login, tile, snap, stage] + layoutPickers {
            control.target = self
            control.action = #selector(change(_:))
        }

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalTo: icon.widthAnchor).isActive = true
        let heading = NSTextField(labelWithString: L("Configurações", "Settings"))
        heading.font = .systemFont(ofSize: 23, weight: .semibold)
        let subtitle = NSTextField(labelWithString: L("Personalize como o Plano abre e organiza suas janelas.", "Choose how Plano opens and arranges your windows."))
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        let header = NSStackView(views: [icon, vertical([heading, subtitle], spacing: 3)])
        header.spacing = 12
        header.alignment = .centerY

        let appearance = group(L("Aparência", "Appearance"), [
            row(L("Idioma", "Language"), control: language),
            row(L("Mostrar o Plano em", "Show Plano in"), control: placement),
            menuName,
            login,
        ])
        let keyboard = group(L("Teclado", "Keyboard"), [
            row(L("Abrir a paleta", "Open palette"), control: shortcut),
            row(L("Organizar a mesa", "Arrange the desktop"), control: arrangeShortcut),
            note(L("Clique no atalho e pressione a nova combinação, com ⌃, ⌥ ou ⌘. Esc cancela.", "Click a shortcut and press the new combination, with ⌃, ⌥ or ⌘. Esc cancels.")),
            note(L("Espaços salvos abrem com ⌃⌥1 a ⌃⌥9, na ordem do menu. Na paleta, ⌘1–9 troca o número do espaço selecionado.", "Saved spaces open with ⌃⌥1 to ⌃⌥9, in menu order. In the palette, ⌘1–9 changes the selected space's number.")),
        ])
        let arrange = group(L("Layout padrão ao organizar a mesa", "Default layout when arranging the desktop"), [
            row(L("Com 2 janelas", "With 2 windows"), control: layoutPickers[0]),
            row(L("Com 3 janelas", "With 3 windows"), control: layoutPickers[1]),
            row(L("Com 4 ou mais", "With 4 or more"), control: layoutPickers[2]),
        ])
        let windows = group(L("Janelas", "Windows"), [
            tile, snap, stage,
            note(L("Com o Organizador de Palco ligado e os apps recentes à mostra, as janelas param antes da faixa lateral.", "With Stage Manager on and recent apps showing, windows stop before the side strip.")),
        ])
        let content = vertical([header, appearance, keyboard, arrange, windows], spacing: 18)
        content.edgeInsets = NSEdgeInsets(top: 22, left: 26, bottom: 24, right: 26)
        for view in [appearance, keyboard, arrange, windows] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -52).isActive = true
        }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 506, height: 670),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("Configurações do Plano", "Plano Settings")
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    private func vertical(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func group(_ title: String, _ rows: [NSView]) -> NSStackView {
        let titleView = NSTextField(labelWithString: title)
        titleView.font = .systemFont(ofSize: 13, weight: .semibold)
        let line = NSBox()
        line.boxType = .separator
        let section = vertical([titleView, line] + rows, spacing: 8)
        for view in [line] + rows where view is NSBox || view is NSStackView {
            view.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        }
        return section
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 454
        return label
    }

    private func row(_ title: String, control: NSControl) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        control.setAccessibilityLabel(title)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [label, spacer, control])
        row.alignment = .centerY
        return row
    }

    @objc private func change(_ sender: NSControl) {
        switch sender {
        case language:
            let index = language.indexOfSelectedItem
            if InterfaceLanguage.allCases.indices.contains(index) { onChange(.language(InterfaceLanguage.allCases[index])) }
        case placement: onChange(.dock(placement.indexOfSelectedItem == 1))
        case menuName: onChange(.spaceName(menuName.state == .on))
        case login: onChange(.login(login.state == .on))
        case let picker as NSPopUpButton where layoutPickers.contains(picker):
            let i = layoutPickers.firstIndex(of: picker) ?? 0
            let choices = Self.layoutChoices[i]
            if choices.indices.contains(picker.indexOfSelectedItem) { onChange(.defaultLayout(i + 2, choices[picker.indexOfSelectedItem])) }
        case tile: onChange(.tiling(tile.state == .on))
        case snap: onChange(.snapKeys(snap.state == .on))
        case stage: onChange(.stageManager(stage.state == .on))
        default: break
        }
    }
}

/// A button that shows a shortcut; click it and press the new one.
@MainActor
final class ShortcutRecorder: NSButton {
    var shortcut: Shortcut? { didSet { if monitor == nil { title = shortcut?.label ?? "" } } }
    var onRecord: (Shortcut) -> Void = { _ in }
    var onRecordingChange: (Bool) -> Void = { _ in }
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .push
        target = self
        action = #selector(toggle)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggle() { if monitor == nil { start() } else { stop() } }

    private func start() {
        title = L("Pressione o atalho…", "Press the shortcut…")
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only plain values cross into the main actor; the event itself stays here.
            let (code, flags, characters) = (event.keyCode, event.modifierFlags, event.charactersIgnoringModifiers ?? "")
            MainActor.assumeIsolated { self?.pressed(code, flags, characters) }
            return nil
        }
    }

    private func pressed(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String) {
        if code == 53 { stop(); return }   // Esc
        guard let recorded = Shortcut(keyCode: code, flags: flags, characters: characters) else { NSSound.beep(); return }
        stop()
        onRecord(recorded)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onRecordingChange(false)
        title = shortcut?.label ?? ""
    }

    /// Closing Settings mid-recording must not leave the shortcuts switched off.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, monitor != nil { stop() }
    }
}
