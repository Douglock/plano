import AppKit
import RoomsCore

/// "Which windows belong in this room?" Every open window appears as a card, the way
/// Mission Control shows them. Click to add; the number on a card is its place in the
/// room, and 1 is the main window. Name the room, press Enter.
@MainActor
final class RoomPicker: NSObject, NSTextFieldDelegate {
    enum Assortment: Int {
        case automatic, split, columns, grid, current

        var kind: LayoutKind {
            switch self {
            case .automatic, .split: .auto
            case .columns: .columns
            case .grid: .grid
            case .current: .saved
            }
        }
    }

    struct Choice {
        let name: String
        /// The room's name when the picker opened; empty for a new room. Differs
        /// from `name` when you rename it.
        let originalName: String
        let about: String
        let windows: [LiveWindow]
        /// Which opening of the picker this came from (see `finishSaving`).
        let session: Int
        let arrangement: Assortment
        let width: CGFloat
        let height: CGFloat
    }

    /// Create or Save was pressed. The picker stays up (covering the desk) until the
    /// app calls `hide()`.
    var onDone: (Choice) -> Void = { _ in }
    /// "Excluir espaço" was confirmed (edit mode only).
    var onDelete: (String) -> Void = { _ in }
    private let deleteButton = NSButton(title: L("Excluir espaço", "Delete Space"), target: nil, action: nil)
    private var deleteArmed = false
    private var editingName = ""
    /// The name stopped changing (half a second after typing).
    var onNameSettled: (String) -> Void = { _ in }
    private var nameWork: DispatchWorkItem?
    var isVisible: Bool { panel?.isVisible ?? false }

    private var panel: PickerPanel?
    private var windows: [LiveWindow] = []
    private var order: [Int] = []          // selected window indices, in room order
    private var cards: [PickerCard] = []
    private let nameField = NSTextField()
    private let aboutField = NSTextField()
    /// What you've written about the room ("the deck, its research tabs, the notes").
    var about: String { aboutField.stringValue.trimmingCharacters(in: .whitespaces) }

    /// Fills in what the room is about (from a template) unless you've written something.
    func suggestAbout(_ text: String) {
        if about.isEmpty { aboutField.stringValue = text }
    }
    private let heading = NSTextField(labelWithString: "")
    private let arrangement = NSPopUpButton()
    private let widthSlider = NSSlider(value: 60, minValue: 50, maxValue: 75, target: nil, action: nil)
    private let heightSlider = NSSlider(value: 50, minValue: 25, maxValue: 75, target: nil, action: nil)
    private let widthLabel = NSTextField(labelWithString: "")
    private let heightLabel = NSTextField(labelWithString: "")
    private let diagram = LayoutDiagram()
    private var designArea = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private var testing = false
    private var layoutEdited = false
    private let countLabel = NSTextField(labelWithString: "")
    private var userTouched = false
    var onTest: ([LiveWindow]) -> Void = { _ in }
    private let testButton = NSButton(title: L("Testar e restaurar", "Test and Restore"), target: nil, action: nil)
    private let createButton = NSButton(title: L("Criar espaço", "Create Space"), target: nil, action: nil)
    private let grid = FlippedView()
    private let scroll = NSScrollView()
    private var icons: [String: NSImage] = [:]

    /// `preselected`: indices into `windows`, in room order.
    func show(windows: [LiveWindow], name: String, about: String = "", preselected: [Int], editing: Bool, testing: Bool = false) {
        self.windows = windows
        order = preselected
        self.testing = testing
        layoutEdited = false
        widthSlider.doubleValue = 60
        heightSlider.doubleValue = 50
        saving = false
        session += 1
        userTouched = false
        let panel = self.panel ?? makePanel()
        self.panel = panel
        arrangement.selectItem(at: preselected.count == 3 && !editing ? 1 : 0)

        heading.stringValue = editing ? L("Editar espaço", "Edit Space") : L("Novo espaço", "New Space")
        editingName = editing ? name : ""
        deleteArmed = false
        deleteButton.title = L("Excluir espaço", "Delete Space")
        deleteButton.bezelColor = nil
        deleteButton.isHidden = !editing
        createButton.title = editing ? L("Salvar espaço", "Save Space") : L("Criar espaço", "Create Space")
        nameField.stringValue = name
        aboutField.stringValue = about
        aboutField.isHidden = about.isEmpty

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        designArea = CGRect(origin: .zero, size: screen.visibleFrame.size)
        panel.setFrame(screen.frame, display: false)
        buildCards()
        refresh()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    // MARK: Building

    private func makePanel() -> PickerPanel {
        let panel = PickerPanel()
        panel.onSelectAll = { [weak self] in self?.selectAll() }
        panel.onCancel = { [weak self] in if self?.saving == false { self?.hide() } }

        let blur = NSVisualEffectView()
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        let tint = NSView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(tint)

        // Header: what you're making, its name, how many windows, and the actions.
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        nameField.font = .systemFont(ofSize: 28)
        nameField.placeholderString = L("Nome do espaço", "Space Name")
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.focusRingType = .none
        nameField.delegate = self
        nameField.cell?.usesSingleLineMode = true
        nameField.cell?.isScrollable = true
        nameField.setAccessibilityLabel(L("Nome do espaço", "Space Name"))
        aboutField.font = .systemFont(ofSize: 14)
        aboutField.placeholderString = L("O que tem neste espaço? Por exemplo, arquivos e abas de trabalho.", "What’s in this space? For example, work files and tabs.")
        aboutField.isBordered = false
        aboutField.drawsBackground = false
        aboutField.focusRingType = .none
        aboutField.textColor = .secondaryLabelColor
        aboutField.delegate = self
        aboutField.cell?.usesSingleLineMode = true
        aboutField.cell?.isScrollable = true
        aboutField.setAccessibilityLabel(L("O que tem neste espaço", "What’s in this space"))
        countLabel.font = .systemFont(ofSize: 13)
        countLabel.textColor = .secondaryLabelColor
        let cancel = NSButton(title: L("Cancelar", "Cancel"), target: self, action: #selector(cancelClicked))
        cancel.bezelStyle = .push
        cancel.controlSize = .large
        createButton.target = self
        createButton.action = #selector(createClicked)
        createButton.bezelStyle = .push
        createButton.controlSize = .large
        createButton.bezelColor = StatusIcon.violet
        createButton.hasDestructiveAction = false
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        deleteButton.bezelStyle = .push
        deleteButton.controlSize = .large
        testButton.target = self
        testButton.action = #selector(testClicked)
        testButton.bezelStyle = .push
        testButton.controlSize = .large
        let actions = NSStackView(views: [countLabel, NSView(), deleteButton, cancel, testButton, createButton])
        actions.spacing = 8
        actions.alignment = .centerY
        let rule = NSBox()
        rule.boxType = .separator
        arrangement.addItems(withTitles: [L("Automático", "Automatic"), L("Principal à esquerda", "Main on the left"), L("Colunas", "Columns"), L("Grade", "Grid"), L("Posições atuais", "Current Positions")])
        arrangement.autoenablesItems = false
        arrangement.target = self
        arrangement.action = #selector(changeDesign)
        let design = NSStackView(views: [arrangement, widthLabel, widthSlider, heightLabel, heightSlider, diagram])
        design.spacing = 6
        design.alignment = .centerY
        for slider in [widthSlider, heightSlider] {
            slider.target = self
            slider.action = #selector(changeDesign)
            slider.isContinuous = true
            slider.widthAnchor.constraint(equalToConstant: 72).isActive = true
        }
        widthSlider.setAccessibilityLabel(L("Largura da janela principal", "Main window width"))
        heightSlider.setAccessibilityLabel(L("Altura da janela superior à direita", "Upper-right window height"))
        diagram.widthAnchor.constraint(equalToConstant: 76).isActive = true
        diagram.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let headerStack = NSStackView(views: [heading, nameField, aboutField, design, rule, actions])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 12
        headerStack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        for v in [nameField, aboutField, rule, actions] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: headerStack.widthAnchor, constant: -48).isActive = true
        }

        let header: NSView
        if let glass = Glass.surface(headerStack) {
            header = glass
        } else {
            let material = NSVisualEffectView()
            material.material = .popover
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = 24
            material.layer?.masksToBounds = true
            headerStack.translatesAutoresizingMaskIntoConstraints = false
            material.addSubview(headerStack)
            NSLayoutConstraint.activate([
                headerStack.leadingAnchor.constraint(equalTo: material.leadingAnchor),
                headerStack.trailingAnchor.constraint(equalTo: material.trailingAnchor),
                headerStack.topAnchor.constraint(equalTo: material.topAnchor),
                headerStack.bottomAnchor.constraint(equalTo: material.bottomAnchor),
            ])
            header = material
        }
        header.translatesAutoresizingMaskIntoConstraints = false

        let hint = NSTextField(labelWithString: L("Selecione as janelas. A primeira fica em destaque.     ⌘A Todas     Esc Voltar", "Select windows. The first one is featured.     ⌘A All     Esc Back"))
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = NSColor.white.withAlphaComponent(0.85)
        hint.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        for v in [header, hint, scroll] { blur.addSubview(v) }
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            tint.topAnchor.constraint(equalTo: blur.topAnchor),
            tint.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
            header.topAnchor.constraint(equalTo: blur.safeAreaLayoutGuide.topAnchor, constant: 48),
            header.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
            header.widthAnchor.constraint(equalToConstant: 640),
            hint.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            hint.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 24),
            scroll.leadingAnchor.constraint(equalTo: blur.leadingAnchor, constant: 48),
            scroll.trailingAnchor.constraint(equalTo: blur.trailingAnchor, constant: -48),
            scroll.bottomAnchor.constraint(equalTo: blur.bottomAnchor, constant: -48),
        ])
        panel.contentView = blur
        return panel
    }

    private func buildCards() {
        grid.subviews.forEach { $0.removeFromSuperview() }
        cards = windows.enumerated().map { i, win in
            let card = PickerCard(
                icon: icon(win.bundleID),
                app: win.app.localizedName ?? win.bundleID,
                title: win.title,
                note: win.app.isHidden ? L("Oculta", "Hidden") : (win.isMinimized ? L("Minimizada", "Minimized") : nil)
            )
            card.onClick = { [weak self] in self?.toggle(i) }
            grid.addSubview(card)
            return card
        }
        layoutGrid()
    }

    private func layoutGrid() {
        let size = CGSize(width: 240, height: 168), gap: CGFloat = 16
        let available = max(size.width, (panel?.frame.width ?? 1200) - 96)
        let columns = max(1, Int((available + gap) / (size.width + gap)))
        let used = CGFloat(columns) * size.width + CGFloat(columns - 1) * gap
        let inset = max(0, (available - used) / 2)
        for (i, card) in cards.enumerated() {
            let row = i / columns, col = i % columns
            card.frame = CGRect(x: inset + CGFloat(col) * (size.width + gap), y: CGFloat(row) * (size.height + gap), width: size.width, height: size.height)
        }
        let rows = (cards.count + columns - 1) / columns
        grid.frame = CGRect(x: 0, y: 0, width: available, height: max(0, CGFloat(rows) * (size.height + gap) - gap))
    }

    // MARK: Selecting

    private func toggle(_ i: Int) {
        userTouched = true
        if let k = order.firstIndex(of: i) { order.remove(at: k) } else { order.append(i) }
        refresh()
    }

    private func selectAll() {
        userTouched = true
        for i in windows.indices where !order.contains(i) { order.append(i) }
        refresh()
    }

    private var chosenArrangement: Assortment { Assortment(rawValue: arrangement.indexOfSelectedItem) ?? .automatic }

    @objc private func changeDesign() {
        layoutEdited = true
        refresh()
    }

    private func refresh() {
        for (i, card) in cards.enumerated() {
            card.position = order.firstIndex(of: i).map { $0 + 1 }
        }
        let n = order.count
        arrangement.item(at: 1)?.isEnabled = (2...3).contains(n)
        if chosenArrangement == .split, !(2...3).contains(n) { arrangement.selectItem(at: 0) }
        if n == 3, !layoutEdited, editingName.isEmpty { arrangement.selectItem(at: 1) }
        arrangement.isHidden = testing
        diagram.isHidden = testing || chosenArrangement == .current
        widthSlider.isHidden = testing || chosenArrangement != .split
        heightSlider.isHidden = widthSlider.isHidden || n != 3
        widthLabel.isHidden = widthSlider.isHidden
        heightLabel.isHidden = heightSlider.isHidden
        widthLabel.stringValue = L("Largura \(widthSlider.integerValue)%", "Width \(widthSlider.integerValue)%")
        heightLabel.stringValue = L("Altura \(heightSlider.integerValue)%", "Height \(heightSlider.integerValue)%")
        let layout = chosenArrangement
        diagram.area = designArea
        diagram.frames = layout == .current ? [] :
            (layout == .split ? Tiler.splitFrames(in: designArea, count: n, mainShare: widthSlider.doubleValue / 100,
                                                  upperShare: heightSlider.doubleValue / 100) : nil)
            ?? Tiler.frames(count: n, kind: layout.kind, in: designArea)
        countLabel.stringValue = n == 0 ? L("Selecione uma janela", "Select a window") : (n == 1 ? L("1 janela", "1 window") : L("\(n) janelas", "\(n) windows"))
        testButton.isEnabled = n > 0 && n <= 4
        createButton.isEnabled = n > 0 && !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Actions

    @objc private func testClicked() {
        guard !saving, (1...4).contains(order.count) else { return }
        let selected = order.map { windows[$0] }
        hide()
        onTest(selected)
    }

    @objc private func createClicked() { create() }
    // Once Create is pressed the save is under way (the app closes the picker when
    // it's done): Cancel, Esc and Delete no longer apply.
    @objc private func cancelClicked() { if !saving { hide() } }

    /// First click arms it (red), second click deletes. Windows are never closed.
    @objc private func deleteClicked() {
        guard !editingName.isEmpty, !saving else { return }
        if deleteArmed {
            hide()
            onDelete(editingName)
        } else {
            deleteArmed = true
            deleteButton.title = L("Confirme a exclusão", "Confirm Deletion")
            deleteButton.bezelColor = .systemRed
        }
    }

    /// Set once Create is pressed, so a second press while the app measures the
    /// windows doesn't save the room twice.
    private var saving = false
    private var session = 0

    /// Closes the picker once its save has measured the windows behind it, unless it
    /// has since been reopened for something else.
    func finishSaving(_ session: Int) {
        guard session == self.session, saving else { return }
        saving = false
        hide()
    }

    private func create() {
        guard !saving else { return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !order.isEmpty else { NSSound.beep(); return }
        saving = true
        let chosen = order.map { windows[$0] }
        // The app hides the picker once it has measured the windows behind it.
        onDone(Choice(name: name, originalName: editingName, about: about, windows: chosen, session: session,
                      arrangement: chosenArrangement, width: widthSlider.doubleValue / 100, height: heightSlider.doubleValue / 100))
    }

    func controlTextDidChange(_ obj: Notification) {
        refresh()
        nameWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, isVisible else { return }
            onNameSettled(nameField.stringValue.trimmingCharacters(in: .whitespaces))
        }
        nameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): create(); return true
        case #selector(NSResponder.cancelOperation(_:)): if !saving { hide() }; return true
        default: return false
        }
    }

    private func icon(_ bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 48, height: 48)
        icons[bundleID] = image
        return image
    }
}

/// Full-screen, takes keystrokes without activating Rooms.
private final class PickerPanel: NSPanel {
    var onSelectAll: () -> Void = {}
    var onCancel: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
    }

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "a",
           !(firstResponder is NSTextView && !((firstResponder as? NSTextView)?.string.isEmpty ?? true)) {
            onSelectAll()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel() }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One window: app icon, app name, window title. Selected cards carry their number.
private final class PickerCard: NSView {
    var onClick: () -> Void = {}
    var position: Int? { didSet { applyState() } }
    private let noteLabel = NSTextField(labelWithString: "")
    private var baseNote: String?

    private let badge = NSTextField(labelWithString: "")
    private let badgeBack = NSView()

    init(icon: NSImage?, app: String, title: String, note: String?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 16
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(app), \(title)")

        let iconView = NSImageView(image: icon ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 48).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let appLabel = NSTextField(labelWithString: app)
        appLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        appLabel.lineBreakMode = .byTruncatingTail
        let titleLabel = NSTextField(wrappingLabelWithString: title.isEmpty ? " " : title)
        titleLabel.font = .systemFont(ofSize: 12)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .center
        baseNote = note
        noteLabel.font = .systemFont(ofSize: 12)
        noteLabel.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [iconView, appLabel, titleLabel, noteLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.setCustomSpacing(12, after: iconView)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        badgeBack.wantsLayer = true
        badgeBack.layer?.cornerRadius = 14
        badgeBack.translatesAutoresizingMaskIntoConstraints = false
        badge.font = .systemFont(ofSize: 13, weight: .semibold)
        badge.textColor = .white
        badge.alignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        badgeBack.addSubview(badge)
        addSubview(badgeBack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 208),
            badgeBack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            badgeBack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            badgeBack.widthAnchor.constraint(equalToConstant: 28),
            badgeBack.heightAnchor.constraint(equalToConstant: 28),
            badge.centerXAnchor.constraint(equalTo: badgeBack.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: badgeBack.centerYAnchor),
        ])
        applyState()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseUp(with event: NSEvent) { onClick() }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyState() }

    private func applyState() {
        let selected = position != nil
        badge.stringValue = position.map(String.init) ?? ""
        badgeBack.isHidden = !selected
        alphaValue = selected ? 1 : 0.72
        layer?.borderWidth = selected ? 3 : 1
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.94).cgColor
            layer?.borderColor = (selected ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            badgeBack.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        noteLabel.stringValue = baseNote ?? ""
        noteLabel.isHidden = baseNote == nil
        setAccessibilityValue(selected ? L("Selecionada, número \(position!)", "Selected, number \(position!)") : L("Disponível", "Available"))
    }
}


@MainActor
private final class LayoutDiagram: NSView {
    var area = CGRect.zero
    var frames: [CGRect] = [] { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        guard area.width > 0, area.height > 0 else { return }
        for (index, frame) in frames.enumerated() {
            let cell = CGRect(x: frame.minX / area.width * bounds.width,
                              y: frame.minY / area.height * bounds.height,
                              width: frame.width / area.width * bounds.width,
                              height: frame.height / area.height * bounds.height).insetBy(dx: 1, dy: 1)
            (index == 0 ? StatusIcon.violet : NSColor.secondaryLabelColor.withAlphaComponent(0.5)).setFill()
            NSBezierPath(roundedRect: cell, xRadius: 2, yRadius: 2).fill()
        }
    }
}
