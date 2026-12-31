import AppKit
import RoomsCore

/// The floating field: type a room's name, press Enter, walk in.
@MainActor
final class PaletteController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    // Supplied by the app.
    var rooms: () -> [Room] = { [] }
    var loadError: () -> String? = { nil }
    var recency: () -> [String: Date] = { [:] }
    var currentRoomID: () -> String? = { nil }
    var willShow: () -> Void = {}
    var onChoose: (Room) -> Void = { _ in }
    var onSave: (String) -> Void = { _ in }
    /// The windows open now, on every display, to go to one by name.
    var windows: () -> [LiveWindow] = { [] }
    var onGo: (LiveWindow) -> Void = { _ in }
    var onTest: () -> Void = {}
    var onArrange: (WindowEngine.DesktopLayout) -> Void = { _ in }
    var layoutsForDesktop: (WindowEngine.DesktopWindows, Set<CGWindowID>) -> [WindowEngine.DesktopLayout] = { _, _ in [] }
    var suggestCombination: (WindowEngine.DesktopWindows) -> Set<CGWindowID>? = { _ in nil }
    private var desktopWindows: WindowEngine.DesktopWindows?
    private var selectedWindows: Set<CGWindowID> = []
    private let windowPicker = NSPopUpButton(frame: .zero, pullsDown: true)
    /// One icon per window of the desk: click (or ⌥1…9) to leave it out or bring it back.
    private let windowChips = NSStackView()
    /// The chips, in order, so ⌥n finds its window. Past this many the menu takes over.
    private var chipWindows: [CGWindowID] = []
    private let maxChips = 12
    private let combinationButton = NSButton(title: L("Sugerir combinação", "Suggest a group"), target: nil, action: nil)
    private let partialSelection = NSTextField(labelWithString: L("Só as janelas escolhidas serão movidas.", "Only the selected windows will move."))
    private let layoutHeading = NSTextField(labelWithString: "")
    private let layoutButtons = NSStackView()
    private let layoutSuggestions = NSStackView()
    private let noLayoutMessage = NSTextField(labelWithString: L("As janelas selecionadas não cabem juntas neste monitor.", "The selected windows don't fit together on this display."))
    private let layoutControls = NSStackView()
    private var desktopWindowCount = 0
    private let desktopPreview = DesktopLayoutPreview(frame: .zero)
    private var desktopLayouts: [WindowEngine.DesktopLayout] = []
    private var hoveredLayout: LayoutKind?
    private var previewSavedRoom = false
    /// The selected room changed (nil: nothing to preview).
    var onPreview: (Room?) -> Void = { _ in }
    var onLayoutChange: (Room, LayoutKind) -> Void = { _, _ in }
    /// The next layout worth trying for a room (forward or back), skipping ones that
    /// don't fit; nil when only one layout fits on this screen.
    var nextLayout: (Room, Bool) -> LayoutKind? = { room, forward in forward ? room.layout.next : room.layout.previous }
    /// The room's layout on the display you're working on.
    var layoutFor: (Room) -> LayoutKind = { $0.layout }
    /// The room's direct key (1 means ⌃⌥1), and assigning one with ⌘1…9.
    var shortcutFor: (Room) -> Int? = { _ in nil }
    var onAssignShortcut: (Room, Int) -> Void = { _, _ in }
    var onRemember: (Room) -> Void = { _ in }
    var onDelete: (Room) -> Void = { _ in }
    /// Brings back the last deleted room; false when there's nothing to undo.
    var onUndo: () -> Bool = { false }
    /// The palette closed without walking into a room.
    var onCancel: () -> Void = {}

    private enum Item {
        case room(Room)
        case window(LiveWindow)
        case save(String)
    }

    var isVisible: Bool { panel.isVisible }
    var onVisibilityChange: (() -> Void)? {
        get { panel.onVisibilityChange }
        set { panel.onVisibilityChange = newValue }
    }
    /// Where the panel is on screen (Cocoa coordinates), so previews can avoid it.
    var frame: CGRect? { panel.isVisible ? panel.frame : nil }

    private let width: CGFloat = 600
    private let maxRows = 7
    private let maxWindows = 5
    private let panel = PalettePanel()
    private let field = NSTextField()
    private let divider = NSBox()
    private let list = NSStackView()
    private let footerHint = NSTextField(labelWithString: L("↵ Abrir", "↵ Open"))
    private let footerLeft = NSTextField(labelWithString: "")
    private let stack = NSStackView()
    private var rows: [ResultRow] = []
    private var items: [Item] = []
    private var selected = 0
    private var topEdge: CGFloat = 0
    private var iconCache: [String: NSImage] = [:]

    override init() {
        super.init()
        build()
    }

    private var heldFlags: NSEvent.ModifierFlags = []
    private var releaseTimer: Timer?
    private var chooseOnRelease = false

    func toggle() { isVisible ? hide() : show() }

    func toggleOnRelease(_ flags: NSEvent.ModifierFlags) {
        if releaseTimer != nil { return }
        if isVisible { hide(); return }
        show()
        footerHint.stringValue = L("↑↓ Escolher    Soltar para abrir", "↑↓ Select    Release to open")
        heldFlags = flags
        guard NSEvent.modifierFlags.intersection(flags) == flags else { return }
        releaseTimer = Timer.scheduledTimer(timeInterval: 0.035, target: self,
                                            selector: #selector(checkShortcutRelease), userInfo: nil, repeats: true)
    }

    @objc private func checkShortcutRelease() {
        modifierFlagsChanged(NSEvent.modifierFlags)
    }

    private func modifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard !heldFlags.isEmpty, flags.intersection(heldFlags) != heldFlags else { return }
        let shouldChoose = chooseOnRelease
        clearReleaseShortcut()
        guard shouldChoose, panel.isKeyWindow, selected < items.count, case .room = items[selected] else { return }
        choose()
    }

    private func clearReleaseShortcut() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        heldFlags = []
        chooseOnRelease = false
        footerHint.stringValue = L("↵ Abrir", "↵ Open")
    }

    func show() {
        previewSavedRoom = false
        setDesktopWindows(nil)
        willShow()
        field.stringValue = ""
        update()
        position()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
                panel.animator().alphaValue = 1
            }
        }
    }

    /// `keepPreview`: Enter was pressed, so the layout preview stays up while the
    /// windows move underneath it, then fades (the app hides it).
    func hide(keepPreview: Bool = false) {
        guard panel.isVisible, !isClosing else { return }
        clearReleaseShortcut()
        showDesktopPreview(nil)
        isClosing = true
        panel.orderOut(nil)
        isClosing = false
        if !keepPreview { onCancel() }
    }

    private var isClosing = false

    /// Asks for the selected room's preview again (e.g. once the desk has been read).
    func refreshPreview() {
        guard panel.isVisible, selected < items.count, case .room(let room) = items[selected],
              hoveredLayout == nil, layoutSuggestions.isHidden || previewSavedRoom else {
            onPreview(nil)
            return
        }
        onPreview(room)
    }

    /// The windows were read after typing had started: list the ones that match.
    func refreshResults() {
        if panel.isVisible, !field.stringValue.isEmpty { update(keepSelection: selected) }
    }

    func setDesktopWindows(_ desktop: WindowEngine.DesktopWindows?) {
        desktopWindows = desktop
        selectedWindows = desktop?.staged ?? []
        if selectedWindows.isEmpty { selectedWindows = desktop?.ids ?? [] }
        refreshDesktopSelection()
    }

    private func refreshDesktopSelection() {
        let count = desktopWindows?.windows.count ?? 0
        layoutHeading.stringValue = count == 1 ? L("Mesa atual · 1 janela", "Current Desktop · 1 window") : L("Mesa atual · \(count) janelas", "Current Desktop · \(count) windows")
        windowPicker.removeAllItems()
        let selected = selectedWindows.count
        windowPicker.addItem(withTitle: selected == count ? L("Todas as janelas", "All windows") : L("\(selected) de \(count) janelas", "\(selected) of \(count) windows"))
        windowPicker.menu?.autoenablesItems = false
        let all = NSMenuItem(title: L("Selecionar todas", "Select all"), action: #selector(selectAllDesktopWindows), keyEquivalent: "")
        all.target = self
        all.isEnabled = selected != count
        windowPicker.menu?.addItem(all)
        windowPicker.menu?.addItem(.separator())
        for window in desktopWindows?.windows ?? [] {
            guard let id = window.windowID else { continue }
            let app = window.app.localizedName ?? window.bundleID
            let title = window.title.isEmpty || window.title == app ? app : app + " · " + window.title
            let entry = NSMenuItem(title: String(title.prefix(72)), action: #selector(toggleDesktopWindow(_:)), keyEquivalent: "")
            entry.target = self
            entry.image = icon(window.bundleID)
            entry.toolTip = title
            entry.representedObject = NSNumber(value: id)
            entry.state = selectedWindows.contains(id) ? .on : .off
            entry.isEnabled = selectedWindows.count > 1 || entry.state != .on
            windowPicker.menu?.addItem(entry)
        }
        let layouts = desktopWindows.map { layoutsForDesktop($0, selectedWindows) } ?? []
        let usesChips = (2...maxChips).contains(count)
        rebuildChips(usesChips ? desktopWindows?.windows ?? [] : [])
        windowChips.isHidden = !usesChips
        windowPicker.isHidden = count <= 1 || usesChips
        partialSelection.isHidden = !usesChips && selected == count
        partialSelection.stringValue = !usesChips
            ? L("Só as janelas escolhidas serão movidas.", "Only the selected windows will move.")
            : selected == count
                ? L("Clique num ícone ou use ⌥1–9 para deixar uma janela de fora.", "Click an icon or press ⌥1–9 to leave a window out.")
                : L("\(selected) de \(count) janelas serão movidas. Clique ou use ⌥1–9 para incluir.", "\(selected) of \(count) windows will move. Click or press ⌥1–9 to include.")
        combinationButton.isHidden = count <= 2 || !layouts.isEmpty
        setLayoutSuggestions(count: selected, layouts: layouts)
    }

    @objc private func selectAllDesktopWindows() {
        selectedWindows = desktopWindows?.ids ?? []
        refreshDesktopSelection()
    }

    private func rebuildChips(_ windows: [LiveWindow]) {
        for chip in windowChips.arrangedSubviews {
            windowChips.removeArrangedSubview(chip)
            chip.removeFromSuperview()
        }
        chipWindows = windows.compactMap(\.windowID)
        for window in windows {
            guard let id = window.windowID, let index = chipWindows.firstIndex(of: id) else { continue }
            let app = window.app.localizedName ?? window.bundleID
            let title = window.title.isEmpty || window.title == app ? app : app + " · " + window.title
            let chip = WindowChip(icon: icon(window.bundleID), number: index < 9 ? index + 1 : nil, title: title,
                                  selected: selectedWindows.contains(id), target: self, action: #selector(chipClicked(_:)))
            chip.tag = index
            windowChips.addArrangedSubview(chip)
        }
    }

    @objc private func chipClicked(_ sender: NSButton) { toggleChip(sender.tag) }

    /// ⌥n: false when there's no such chip, so the key goes on to the field.
    @discardableResult
    private func toggleChip(_ index: Int) -> Bool {
        guard !layoutSuggestions.isHidden, !windowChips.isHidden, chipWindows.indices.contains(index) else { return false }
        toggleWindow(chipWindows[index])
        return true
    }

    @objc private func toggleDesktopWindow(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? NSNumber)?.uint32Value else { return }
        toggleWindow(id)
    }

    private func toggleWindow(_ id: CGWindowID) {
        if selectedWindows.contains(id) {
            guard selectedWindows.count > 1 else { return }
            selectedWindows.remove(id)
        } else {
            selectedWindows.insert(id)
        }
        refreshDesktopSelection()
    }

    @objc private func suggestDesktopCombination() {
        guard let desktopWindows, let group = suggestCombination(desktopWindows) else {
            noLayoutMessage.stringValue = L("Escolha uma janela para maximizar ou experimente outra combinação.", "Choose a window to maximize or try a different group.")
            return
        }
        selectedWindows = group
        refreshDesktopSelection()
    }

    private func setLayoutSuggestions(count: Int, layouts: [WindowEngine.DesktopLayout]) {
        showDesktopPreview(nil)
        desktopLayouts = layouts
        desktopWindowCount = desktopWindows?.windows.count ?? 0
        noLayoutMessage.stringValue = L("As janelas selecionadas não cabem juntas neste monitor.", "The selected windows don't fit together on this display.")
        for button in layoutButtons.arrangedSubviews {
            layoutButtons.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        var kinds = layouts.map(\.kind)
        if count > 1, !kinds.contains(.rows) { kinds.append(.rows) }
        for kind in kinds {
            let layout = layouts.first { $0.kind == kind }
            let title: String
            let pattern: StatusIcon.Pattern
            switch kind {
            case .focus: (title, pattern) = (count == 1 ? L("Maximizar", "Maximize") : L("Principal à esquerda", "Main on the left"), .main)
            case .columns: (title, pattern) = (L("Colunas", "Columns"), .columns)
            case .rows: (title, pattern) = (kind.localizedTitle, .rows)
            case .grid: (title, pattern) = (L("Grade", "Grid"), .grid)
            default: continue
            }
            let button = DesktopLayoutButton(title: title, image: StatusIcon.layout(pattern),
                                             target: self, action: #selector(arrangeDesktop(_:)))
            button.bezelStyle = .push
            button.alignment = .left
            button.imagePosition = .imageLeading
            button.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
            let unavailable = L("As janelas precisam de mais altura.", "The windows need more vertical room.")
            button.isEnabled = layout != nil
            button.toolTip = layout == nil ? unavailable : nil
            button.setAccessibilityHelp(layout == nil ? unavailable : L("Clique para aplicar às janelas desta mesa", "Click to apply to this desktop's windows"))
            button.onHover = { [weak self] inside in
                guard let self, self.isVisible, !self.layoutSuggestions.isHidden else { return }
                if inside {
                    self.showDesktopPreview(layout, unavailableKind: layout == nil ? kind : nil, message: unavailable)
                }
                else if self.hoveredLayout == kind { self.showDesktopPreview(nil) }
            }
            layoutButtons.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: layoutButtons.widthAnchor).isActive = true
        }
        updateSuggestionsVisibility()
        if isVisible { resize() }
    }

    private func updateSuggestionsVisibility() {
        layoutControls.isHidden = layoutButtons.arrangedSubviews.isEmpty
        noLayoutMessage.isHidden = !desktopLayouts.isEmpty
        layoutSuggestions.isHidden = desktopWindowCount == 0 || !field.stringValue.isEmpty
        if layoutSuggestions.isHidden { showDesktopPreview(nil) }
    }

    private func showDesktopPreview(_ layout: WindowEngine.DesktopLayout?,
                                    unavailableKind: LayoutKind? = nil, message: String = "") {
        hoveredLayout = layout?.kind ?? unavailableKind
        desktopPreview.show(layout, message: unavailableKind == nil ? nil : message)
        if hoveredLayout != nil {
            previewSavedRoom = false
            onPreview(nil)
        }
    }

    @objc private func arrangeDesktop(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let layout = desktopLayouts.first(where: { $0.kind.rawValue == id }) else { return }
        hide()
        onArrange(layout)
    }

    // MARK: Building

    private func build() {
        panel.delegate = self
        panel.onModifierChange = { [weak self] flags in self?.modifierFlagsChanged(flags) }
        panel.onShortcutArrow = { [weak self] event in
            guard let self, !heldFlags.isEmpty, event.modifierFlags.intersection(heldFlags) == heldFlags else { return false }
            switch event.keyCode {
            case 125: move(1)
            case 126: move(-1)
            default: return false
            }
            chooseOnRelease = true
            return true
        }
        panel.onCommandT = { [weak self] in self?.onTest() }
        panel.onOptionDigit = { [weak self] n in self?.toggleChip(n - 1) ?? false }
        panel.onCommandDelete = { [weak self] in
            guard let self, field.stringValue.isEmpty, selected < items.count, case .room(let room) = items[selected] else { return false }
            delete(room)
            return true
        }
        panel.onCommandZ = { [weak self] in
            guard let self, onUndo(), isVisible else { return }
            update(keepSelection: selected)
        }
        panel.onCommandS = { [weak self] in
            guard let self, selected < items.count, case .room(let room) = items[selected], !room.windows.isEmpty else { return }
            onRemember(room)
        }
        panel.onCommandDigit = { [weak self] n in
            guard let self, selected < items.count, case .room(let room) = items[selected] else { return }
            onAssignShortcut(room, n)
            update(keepSelection: selected)
        }

        // Field row
        let glyph = NSImageView(image: StatusIcon.doorway())
        glyph.contentTintColor = .white
        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.backgroundColor = StatusIcon.violet.cgColor
        badge.layer?.cornerRadius = 11
        badge.widthAnchor.constraint(equalToConstant: 38).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 38).isActive = true
        glyph.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(glyph)
        NSLayoutConstraint.activate([
            glyph.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 23, weight: .medium)
        field.placeholderString = L("Ir a uma janela, buscar ou criar um espaço", "Go to a window, find or create a space")
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(L("Buscar janelas e espaços", "Find windows and spaces"))
        let fieldRow = NSStackView(views: [badge, field])
        fieldRow.spacing = 12
        fieldRow.alignment = .centerY
        fieldRow.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        fieldRow.heightAnchor.constraint(equalToConstant: 62).isActive = true

        divider.boxType = .separator

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 4

        // Footer
        footerLeft.font = .systemFont(ofSize: 12)
        footerLeft.textColor = .secondaryLabelColor
        footerHint.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        footerHint.textColor = .tertiaryLabelColor
        let footer = NSStackView(views: [footerLeft, NSView(), footerHint])
        footer.alignment = .centerY
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        footer.heightAnchor.constraint(equalToConstant: 32).isActive = true

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        layoutHeading.font = .systemFont(ofSize: 12, weight: .semibold)
        layoutHeading.textColor = .secondaryLabelColor
        layoutButtons.orientation = .vertical
        layoutButtons.alignment = .leading
        layoutButtons.spacing = 6
        layoutSuggestions.orientation = .vertical
        layoutSuggestions.alignment = .leading
        layoutSuggestions.spacing = 6
        layoutSuggestions.edgeInsets = NSEdgeInsets(top: 4, left: 14, bottom: 6, right: 14)
        windowPicker.setAccessibilityLabel(L("Janelas da mesa", "Desktop windows"))
        let layoutHeader = NSStackView(views: [layoutHeading, windowPicker])
        layoutHeader.spacing = 10
        layoutHeader.alignment = .centerY
        layoutSuggestions.addArrangedSubview(layoutHeader)
        windowChips.spacing = 4
        windowChips.alignment = .top
        windowChips.setAccessibilityLabel(L("Janelas da mesa", "Desktop windows"))
        layoutSuggestions.addArrangedSubview(windowChips)
        layoutControls.addArrangedSubview(layoutButtons)
        layoutControls.addArrangedSubview(desktopPreview)
        layoutControls.alignment = .centerY
        layoutControls.spacing = 16
        layoutButtons.widthAnchor.constraint(equalToConstant: 180).isActive = true
        desktopPreview.heightAnchor.constraint(equalToConstant: 132).isActive = true
        layoutSuggestions.addArrangedSubview(layoutControls)
        noLayoutMessage.font = .systemFont(ofSize: 12)
        noLayoutMessage.textColor = .secondaryLabelColor
        combinationButton.target = self
        combinationButton.action = #selector(suggestDesktopCombination)
        let unavailable = NSStackView(views: [noLayoutMessage, combinationButton])
        unavailable.spacing = 10
        layoutSuggestions.addArrangedSubview(unavailable)
        partialSelection.font = .systemFont(ofSize: 11)
        partialSelection.textColor = .secondaryLabelColor
        layoutSuggestions.addArrangedSubview(partialSelection)
        layoutControls.widthAnchor.constraint(equalTo: layoutSuggestions.widthAnchor, constant: -28).isActive = true
        stack.setViews([fieldRow, divider, layoutSuggestions, list, footer], in: .top)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [fieldRow, divider, layoutSuggestions, list, footer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])

        // One glass surface on macOS 26; a matching material before that.
        if let glass = Glass.surface(container) {
            panel.contentView = glass
            // Glass draws its own edge; the window's rectangular shadow would show behind the corners.
            panel.hasShadow = false
        } else {
            let material = NSVisualEffectView()
            material.material = .popover
            material.blendingMode = .behindWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = 24
            material.layer?.masksToBounds = true
            container.translatesAutoresizingMaskIntoConstraints = false
            material.addSubview(container)
            NSLayoutConstraint.activate([
                container.leadingAnchor.constraint(equalTo: material.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: material.trailingAnchor),
                container.topAnchor.constraint(equalTo: material.topAnchor),
                container.bottomAnchor.constraint(equalTo: material.bottomAnchor),
            ])
            panel.contentView = material
        }
    }

    // MARK: Results

    private func update(keepSelection: Int = 0) {
        let query = field.stringValue
        updateSuggestionsVisibility()
        rows.forEach { $0.removeFromSuperview() }
        rows = []

        items = []
        if let error = loadError() {
            rows = [ResultRow(title: L("Erro ao abrir os espaços", "Could Not Open Spaces"), detail: error, icons: [], accessory: nil, interactive: false)]
        } else {
            let all = rooms()
            let matches = Matcher.rank(query, rooms: all, recency: recency()).prefix(maxRows)
            let current = currentRoomID()
            let open = windows()
            let found = Matcher.windows(query, in: open.map { ($0.app.localizedName ?? $0.bundleID, $0.title) }).prefix(maxWindows).map { open[$0] }
            // Windows come after the spaces you clearly named and before the loose matches.
            for match in matches where query.isEmpty || match.score >= Matcher.sure { addRow(for: match.room, current: current) }
            for window in found where rows.count < maxRows { addRow(for: window) }
            for match in matches where !query.isEmpty && match.score < Matcher.sure && rows.count < maxRows { addRow(for: match.room, current: current) }

            // Any name can become a room: pick its windows. An existing name edits that room.
            let name = query.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                let existing = all.first { Matcher.fold($0.name) == Matcher.fold(name) }
                    ?? matches.first.map(\.room).flatMap { $0.aliases.contains { Matcher.fold($0) == Matcher.fold(name) } ? $0 : nil }
                let symbol = NSImage(systemSymbolName: "plus.rectangle.on.rectangle", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
                items.append(.save(existing?.name ?? name))
                rows.append(ResultRow(
                    title: existing.map { L("Escolher janelas de “\($0.name)”…", "Choose windows for “\($0.name)”…") }
                        ?? L("Criar espaço “\(RoomTemplate.matching(name)?.name ?? name)”…", "Create space “\(RoomTemplate.matching(name)?.name ?? name)”…"),
                    detail: L("Selecione as janelas abertas", "Select open windows"),
                    icons: symbol.map { [$0] } ?? [], accessory: nil, interactive: true))
            }
            if rows.isEmpty {
                rows = [ResultRow(title: L("Nenhum espaço salvo", "No saved spaces"), detail: L("Digite um nome para salvar sua mesa", "Enter a name to save your desktop"), icons: [], accessory: nil, interactive: false)]
            }
        }

        for (i, row) in rows.enumerated() {
            row.onHover = { [weak self] in self?.select(i, preview: false) }
            row.onClick = { [weak self] in self?.select(i); self?.choose() }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        selected = min(keepSelection, max(items.count - 1, 0))
        refreshSelection()
        resize()
    }

    #if DEBUG
    /// For development builds: types into the field, or presses Return.
    func type(_ text: String?) {
        guard let text else { choose(); return }
        field.stringValue = text
        update()
    }
    #endif

    private func addRow(for room: Room, current: String?) {
        let index = rows.count
        // The icons already show which apps; the words stay short.
        let count = room.windows.isEmpty
            ? (room.apps.isEmpty ? L("Sem apps", "No apps") : (room.apps.count == 1 ? "1 app" : "\(room.apps.count) apps"))
            : (room.windows.count == 1 ? L("1 janela", "1 window") : L("\(room.windows.count) janelas", "\(room.windows.count) windows"))
        let detail = [room.kind, count].compactMap { $0 }.joined(separator: " · ")
        var bundles: [String] = []
        for id in room.windows.map(\.bundleID) + room.apps.map(\.bundleID) where !bundles.contains(id) { bundles.append(id) }
        items.append(.room(room))
        rows.append(ResultRow(title: room.name, detail: detail, icons: bundles.compactMap(icon),
                              accessory: Optional([room.id == current ? L("Ativo", "Active") : nil, shortcutFor(room).map { "⌃⌥\($0)" }]
                                  .compactMap { $0 }.joined(separator: "   ")).flatMap { $0.isEmpty ? nil : $0 }, interactive: true))
        rows[index].onDelete = { [weak self] in self?.delete(room) }
        rows[index].onEdit = { [weak self] in
            self?.hide()
            self?.onSave(room.name)
        }
    }

    private func addRow(for window: LiveWindow) {
        let app = window.app.localizedName ?? window.bundleID
        let state = window.isMinimized ? L("Minimizada", "Minimized") : window.app.isHidden ? L("Oculta", "Hidden") : nil
        items.append(.window(window))
        rows.append(ResultRow(title: window.title.isEmpty ? app : window.title,
                              detail: [window.title.isEmpty || window.title == app ? L("Janela", "Window") : app, state].compactMap { $0 }.joined(separator: " · "),
                              icons: icon(window.bundleID).map { [$0] } ?? [], accessory: L("Ir", "Go"), interactive: true))
    }

    private func select(_ i: Int, preview: Bool = true) {
        guard items.indices.contains(i) else { return }
        if preview { showDesktopPreview(nil) }
        previewSavedRoom = preview
        selected = i
        refreshSelection()
    }

    private func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        select((selected + delta + items.count) % items.count)
    }

    /// One click (or ⌘⌫) deletes; ⌘Z brings it back. Its windows are never touched.
    private func delete(_ room: Room) {
        onDelete(room)
        update(keepSelection: max(0, selected - 1))
        footerLeft.stringValue = L("“\(room.name)” excluído. As janelas continuam abertas.    ⌘Z Desfazer", "Deleted “\(room.name)”. The windows stay open.    ⌘Z Undo")
    }

    private func refreshSelection() {
        footerLeft.textColor = .secondaryLabelColor
        for (i, row) in rows.enumerated() { row.isSelected = (i == selected && !items.isEmpty) }
        let room: Room? = if selected < items.count, case .room(let r) = items[selected] { r } else { nil }

        // The footer names the layout of the selected room; Tab changes it.
        if let room, !room.windows.isEmpty {
            footerLeft.stringValue = L("\(layoutFor(room).localizedTitle)    ⇥ Trocar layout    ⌘S Salvar layout", "\(layoutFor(room).localizedTitle)    ⇥ Change Layout    ⌘S Save Layout")
        } else if let id = currentRoomID(), let current = rooms().first(where: { $0.id == id }) {
            footerLeft.stringValue = L("Ativo · \(current.name)", "Active · \(current.name)")
        } else {
            let count = rooms().count
            footerLeft.stringValue = count == 1 ? L("1 espaço", "1 space") : L("\(count) espaços", "\(count) spaces")
        }
        refreshPreview()
    }

    /// Tab / Shift-Tab: try the next layout on the selected room, live.
    private func cycleLayout(forward: Bool) {
        guard selected < items.count, case .room(let room) = items[selected], !room.windows.isEmpty else { return }
        guard let kind = nextLayout(room, forward) else {
            // Say so, rather than Tab seeming to do nothing.
            footerLeft.stringValue = L("Só um layout cabe neste monitor.", "Only one layout fits on this display.")
            NSSound.beep()
            return
        }
        showDesktopPreview(nil)
        previewSavedRoom = true
        onLayoutChange(room, kind)
        update(keepSelection: selected)
    }

    private func choose() {
        guard selected < items.count else { return }
        let item = items[selected]
        switch item {
        case .room(let room):
            hide(keepPreview: true)
            onChoose(room)
        case .window(let window):
            hide()
            onGo(window)
        case .save(let name):
            hide()
            onSave(name)
        }
    }

    // MARK: Geometry

    private func position() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        topEdge = visible.maxY - visible.height * 0.2
        let height = panel.frame.height
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: topEdge - height, width: width, height: height), display: true)
    }

    private func resize() {
        stack.layoutSubtreeIfNeeded()
        let height = stack.fittingSize.height + 24
        let top = panel.isVisible ? panel.frame.maxY : (topEdge == 0 ? panel.frame.maxY : topEdge)
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - height, width: width, height: height), display: true)
    }

    // MARK: App info

    private func icon(_ bundleID: String) -> NSImage? {
        if let cached = iconCache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 24, height: 24)
        iconCache[bundleID] = image
        return image
    }

    // MARK: NSTextFieldDelegate / NSWindowDelegate

    func controlTextDidChange(_ obj: Notification) {
        // Don't filter mid-composition (dead keys, input methods).
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
        update()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            move(1); return true
        case #selector(NSResponder.moveUp(_:)):
            move(-1); return true
        case #selector(NSResponder.insertTab(_:)):
            cycleLayout(forward: true); return true
        case #selector(NSResponder.insertBacktab(_:)):
            cycleLayout(forward: false); return true
        case #selector(NSResponder.insertNewline(_:)):
            choose(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide(); return true
        default:
            return false
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
