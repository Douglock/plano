import AppKit
import RoomsCore

@MainActor
final class SettingsWindow {
    struct State {
        let language: InterfaceLanguage
        let opensAtLogin: Bool
        let showsInDock: Bool
        let showsSpaceName: Bool
        /// Nil in a build without an update channel.
        let checksUpdates: Bool?
        let shortcut: Shortcut
        let arrangeShortcut: Shortcut
        /// For 2, 3, and 4 or more windows.
        let defaultLayouts: [LayoutKind]
        let opening: Opening
        let newColumnShare: Double
        let remembersWidths: Bool
        /// Fingers of the bare swipe that moves the strip; 0 when it's off.
        let stripFingers: Int
        let stripSideWheel: Bool
        let stripPausesStageManager: Bool
        let snapKeys: Bool
        let respectsStageManager: Bool
    }

    /// What Plano does with the windows on your desk as they open and close.
    enum Opening: CaseIterable {
        case nothing, tiling, strip
        var title: String {
            switch self {
            case .nothing: L("Nada, ficam onde estão", "Nothing, they stay where they are")
            case .tiling: L("Mosaico: todas cabem na tela", "Tiling: they all fit the screen")
            case .strip: L("Faixa: cada uma na sua largura", "Strip: each keeps its own width")
            }
        }
    }

    enum Change {
        case language(InterfaceLanguage), login(Bool), dock(Bool), spaceName(Bool), checksUpdates(Bool), shortcut(Shortcut), arrangeShortcut(Shortcut), recording(Bool), defaultLayout(Int, LayoutKind), opening(Opening), newColumnShare(Double), remembersWidths(Bool), stripFingers(Int), stripSideWheel(Bool), stripPausesStageManager(Bool), stripShortcut(StripCommand, Shortcut?), resetStripShortcuts, snapKeys(Bool), stageManager(Bool)
    }

    var onChange: (Change) -> Void = { _ in }
    private var window: NSWindow?
    private let language = NSPopUpButton()
    private let placement = NSPopUpButton()
    private let menuName = NSButton(checkboxWithTitle: L("Mostrar nome do espaço na barra", "Show the space name in the menu bar"), target: nil, action: nil)
    private let shortcut = ShortcutRecorder()
    private let arrangeShortcut = ShortcutRecorder()
    private let login = NSButton(checkboxWithTitle: L("Abrir o Plano ao iniciar a sessão", "Open Plano at login"), target: nil, action: nil)
    private let updates = NSButton(checkboxWithTitle: L("Buscar atualizações uma vez por dia", "Check for updates once a day"), target: nil, action: nil)
    private let updatesNote = NSTextField(wrappingLabelWithString: L("O Plano só usa a internet para isso: pergunta ao site dele qual é a versão mais nova. Você decide quando instalar.", "This is all Plano uses the internet for: it asks its site for the latest version. You decide when to install."))
    /// What ⌃⌥O does with 2, 3, and 4 or more windows.
    private let layoutPickers = [NSPopUpButton(), NSPopUpButton(), NSPopUpButton()]
    private static let layoutChoices: [[LayoutKind]] = [[.columns, .rows], [.focus, .columns, .rows], [.grid, .focus, .columns]]
    private let opening = NSPopUpButton()
    private let newWidth = NSPopUpButton()
    private let rememberWidths = NSButton(checkboxWithTitle: L("Abrir cada app na última largura que você deu a ele", "Open each app at the width you last gave it"), target: nil, action: nil)
    private let fingers = NSPopUpButton()
    private let sideWheel = NSButton(checkboxWithTitle: L("Rolar com a roda lateral do mouse", "Scroll with the mouse's side wheel"), target: nil, action: nil)
    private let pauseStage = NSButton(checkboxWithTitle: L("Pausar o Organizador Visual enquanto a faixa estiver ligada", "Pause Stage Manager while the strip is on"), target: nil, action: nil)
    private let resetKeys = NSButton(title: L("Restaurar atalhos da faixa", "Restore Strip Shortcuts"), target: nil, action: nil)
    private var stripRecorders: [(command: StripCommand, recorder: ShortcutRecorder)] = []
    private let tabs = NSSegmentedControl(labels: [L("Geral", "General"), L("Janelas", "Windows"), L("Faixa", "Strip"), L("Atalhos", "Shortcuts")],
                                          trackingMode: .selectOne, target: nil, action: nil)
    private var pages: [NSView] = []
    private let snap = NSButton(checkboxWithTitle: L("Atalhos para ajustar janelas", "Window arrangement shortcuts"), target: nil, action: nil)
    private let stage = NSButton(checkboxWithTitle: L("Deixar livre a lateral do Organizador Visual", "Keep the Stage Manager strip uncovered"), target: nil, action: nil)

    func show(_ state: State) {
        let existing = window
        let window = existing ?? build()
        self.window = window
        refresh(state)
        if existing == nil { changeTab() }   // the update rows may have just been hidden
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
        updates.state = state.checksUpdates == true ? .on : .off
        updates.isHidden = state.checksUpdates == nil
        updatesNote.isHidden = updates.isHidden
        shortcut.shortcut = state.shortcut
        arrangeShortcut.shortcut = state.arrangeShortcut
        for (i, picker) in layoutPickers.enumerated() where state.defaultLayouts.indices.contains(i) {
            picker.selectItem(at: Self.layoutChoices[i].firstIndex(of: state.defaultLayouts[i]) ?? 0)
        }
        opening.selectItem(at: Opening.allCases.firstIndex(of: state.opening) ?? 0)
        newWidth.selectItem(at: ScrollStrip.shares.firstIndex { abs($0 - state.newColumnShare) < 0.01 } ?? 2)
        rememberWidths.state = state.remembersWidths ? .on : .off
        fingers.selectItem(at: max(0, state.stripFingers - 2))
        sideWheel.state = state.stripSideWheel ? .on : .off
        pauseStage.state = state.stripPausesStageManager ? .on : .off
        for (command, recorder) in stripRecorders { recorder.shortcut = command.shortcut }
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
        opening.addItems(withTitles: Opening.allCases.map(\.title))
        newWidth.addItems(withTitles: ScrollStrip.shares.map(StripCommand.widthTitle))
        fingers.addItems(withTitles: [L("Desligado", "Off"), L("Três dedos", "Three fingers"), L("Quatro dedos", "Four fingers")])
        stripRecorders = StripCommand.withKeys.map { command in
            let recorder = ShortcutRecorder()
            recorder.emptyTitle = L("Sem atalho", "No shortcut")
            recorder.onRecord = { [weak self] in self?.onChange(.stripShortcut(command, $0)) }
            recorder.onClear = { [weak self] in self?.onChange(.stripShortcut(command, nil)) }
            recorder.onRecordingChange = { [weak self] in self?.onChange(.recording($0)) }
            return (command, recorder)
        }
        for control in [language, placement, menuName, login, updates, opening, newWidth, rememberWidths, fingers, sideWheel, pauseStage, resetKeys, snap, stage] + layoutPickers {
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
            updates,
            style(updatesNote),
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
        let onOpen = group(L("Quando uma janela abre", "When a window opens"), [
            row(L("O Plano faz", "Plano does"), control: opening),
            note(L("No mosaico, as outras encolhem para dar lugar. Na faixa, cada uma tem a sua largura: a nova entra ao lado e a mesa rola.", "With tiling, the others shrink to make room. On the strip each one has its own width: the new one goes beside, and the desktop scrolls.")),
        ])
        let windows = group(L("Janelas", "Windows"), [
            snap, stage,
            note(L("Com o Organizador Visual ligado e os apps recentes à mostra, as janelas param antes das miniaturas.", "With Stage Manager on and recent apps showing, windows stop before the side strip.")),
        ])
        let strip = group(L("Faixa de janelas", "Window strip"), [
            row(L("Largura de uma janela nova", "Width of a new window"), control: newWidth),
            rememberWidths,
            row(L("Mover com os dedos, sem tecla", "Swipe with bare fingers"), control: fingers),
            sideWheel,
            note(L("Segure ⇧ para a roda lateral rolar o conteúdo do app. Sobre a faixa, os dedos escolhidos deixam de trocar de tela cheia.", "Hold ⇧ to have the side wheel scroll the app's content. Over the strip, the chosen fingers no longer switch full-screen apps.")),
            pauseStage,
            note(L("Com os dois ligados, cada janela nova abre num palco separado, e a faixa rola só as janelas do palco atual.", "With both on, every new window opens on a stage of its own, and the strip scrolls only the current stage's windows.")),
            note(L("⌃⌥0 liga e desliga a faixa. Com ⌥, dois dedos no trackpad ou a roda comum do mouse também andam por ela.", "⌃⌥0 turns the strip on and off. With ⌥, two fingers on the trackpad or the main mouse wheel move along it too.")),
            note(L("Arraste uma janela pelo título e solte ao lado, em cima ou embaixo de outra: uma marca mostra onde ela vai ficar. Ao desligar, cada janela volta para onde estava.", "Drag a window by its title and let go beside, above or below another: a mark shows where it will be. When you turn the strip off, every window goes back to where it was.")),
        ])
        let stripKeys = group(L("Atalhos da faixa", "Strip shortcuts"), [
            note(L("Valem só com a faixa ligada. Clique e pressione a nova combinação; Delete deixa o comando sem atalho.", "They work only while the strip is on. Click and press the new combination; Delete leaves the command without one.")),
            shortcutList(),
            resetKeys,
        ])
        pages = [[appearance, keyboard], [onOpen, arrange, windows], [strip], [stripKeys]].map { groups in
            let page = vertical(groups, spacing: 22)
            for view in groups { view.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true }
            return page
        }
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(changeTab)
        let content = vertical([header, tabs] + pages, spacing: 18)
        content.edgeInsets = NSEdgeInsets(top: 22, left: 26, bottom: 24, right: 26)
        content.setCustomSpacing(20, after: tabs)
        for view in [tabs] + pages { view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -52).isActive = true }
        content.widthAnchor.constraint(equalToConstant: 520).isActive = true

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("Configurações do Plano", "Plano Settings")
        window.isReleasedWhenClosed = false
        window.contentView = content
        self.window = window
        changeTab()
        return window
    }

    #if DEBUG
    func showPage(_ index: Int) { tabs.selectedSegment = index; changeTab() }
    #endif

    /// Shows one page; the window takes its height and keeps its top edge in place.
    @objc private func changeTab() {
        for (i, page) in pages.enumerated() { page.isHidden = i != tabs.selectedSegment }
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: content.fittingSize)).size
        window.setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    private func shortcutList() -> NSScrollView {
        let list = vertical(stripRecorders.map { row($0.command.title, control: $0.recorder) }, spacing: 6)
        list.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 2, right: 16)
        list.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let clip = TopClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = list
        NSLayoutConstraint.activate([
            list.widthAnchor.constraint(equalTo: clip.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 380),
            scroll.widthAnchor.constraint(equalToConstant: 468),
        ])
        for view in list.arrangedSubviews { view.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -16).isActive = true }
        return scroll
    }

    private final class TopClipView: NSClipView {
        override var isFlipped: Bool { true }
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
        style(NSTextField(wrappingLabelWithString: text))
    }

    private func style(_ label: NSTextField) -> NSTextField {
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 468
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
        case updates: onChange(.checksUpdates(updates.state == .on))
        case login: onChange(.login(login.state == .on))
        case let picker as NSPopUpButton where layoutPickers.contains(picker):
            let i = layoutPickers.firstIndex(of: picker) ?? 0
            let choices = Self.layoutChoices[i]
            if choices.indices.contains(picker.indexOfSelectedItem) { onChange(.defaultLayout(i + 2, choices[picker.indexOfSelectedItem])) }
        case opening:
            let i = opening.indexOfSelectedItem
            if Opening.allCases.indices.contains(i) { onChange(.opening(Opening.allCases[i])) }
        case newWidth:
            let i = newWidth.indexOfSelectedItem
            if ScrollStrip.shares.indices.contains(i) { onChange(.newColumnShare(ScrollStrip.shares[i])) }
        case rememberWidths: onChange(.remembersWidths(rememberWidths.state == .on))
        case fingers:
            let i = fingers.indexOfSelectedItem
            onChange(.stripFingers(i == 0 ? 0 : i + 2))
        case sideWheel: onChange(.stripSideWheel(sideWheel.state == .on))
        case pauseStage: onChange(.stripPausesStageManager(pauseStage.state == .on))
        case resetKeys: onChange(.resetStripShortcuts)
        case snap: onChange(.snapKeys(snap.state == .on))
        case stage: onChange(.stageManager(stage.state == .on))
        default: break
        }
    }
}

/// A button that shows a shortcut; click it and press the new one.
@MainActor
final class ShortcutRecorder: NSButton {
    var shortcut: Shortcut? { didSet { if monitor == nil { title = shortcut?.label ?? emptyTitle } } }
    var emptyTitle = ""
    /// Set when the command can go without a shortcut; Delete then clears it.
    var onClear: (() -> Void)?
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
        if let onClear, code == 51 || code == 117, flags.intersection([.control, .option, .command, .shift]).isEmpty { stop(); onClear(); return }
        guard let recorded = Shortcut(keyCode: code, flags: flags, characters: characters) else { NSSound.beep(); return }
        stop()
        onRecord(recorded)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onRecordingChange(false)
        title = shortcut?.label ?? emptyTitle
    }

    /// Closing Settings mid-recording must not leave the shortcuts switched off.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, monitor != nil { stop() }
    }
}
