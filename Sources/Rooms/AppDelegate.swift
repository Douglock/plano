import AppKit
import RoomsCore
import ServiceManagement
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var checkingUpdates = false
    /// Sparkle downloads, verifies and installs updates. It only exists in a build
    /// made with a public update channel; a local build keeps the manual check.
    private lazy var updater: SPUStandardUpdaterController? =
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") is String
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
    private let settings = SettingsWindow()
    private let palette = PaletteController()
    private let engine = WindowEngine()
    private let automaticTiling = AutomaticTiling()
    private var tilingTimer: Timer?
    private var tilingQueued = false
    private var tilingProbe: DispatchWorkItem?
    private static let tilingWorkspaceEvents = [
        NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
        NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
    ]

    @objc private func toggleFloatingWindow(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? LiveWindow else { return }
        automaticTiling.toggleFloating(window)
        scheduleTilingProbe()
    }

    @objc private func toggleAutomaticTiling() {
        let enable = !defaults.bool(forKey: "automaticTiling")
        if enable {
            AX.refreshTrust()
            guard AX.isTrusted else { askForAccessibility(reason: L("Organizar as janelas automaticamente.", "Organize windows automatically.")); return }
        }
        defaults.set(enable, forKey: "automaticTiling")
        configureAutomaticTiling()
        settings.refresh(settingsState)
    }

    private func configureAutomaticTiling() {
        tilingTimer?.invalidate()
        tilingTimer = nil
        tilingProbe?.cancel()
        tilingProbe = nil
        let workspace = NSWorkspace.shared.notificationCenter
        for name in Self.tilingWorkspaceEvents { workspace.removeObserver(self, name: name, object: nil) }
        automaticTiling.reset()
        guard defaults.bool(forKey: "automaticTiling") else { return }
        automaticTiling.watchChanges { [weak self] in self?.scheduleTilingProbe() }
        for name in Self.tilingWorkspaceEvents {
            workspace.addObserver(self, selector: #selector(tilingWorkspaceChanged(_:)), name: name, object: nil)
        }
        automaticTiling.watchGestures(engine: engine) { [weak self] id, start, point in
            self?.inTurn { [weak self] in
                guard let self, self.defaults.bool(forKey: "automaticTiling") else { return }
                self.automaticTiling.finishGesture(id, from: start, at: point, engine: self.engine)
                self.scheduleTilingProbe()
            }
        }
        let fallback = Timer.scheduledTimer(timeInterval: 2.5, target: self,
                                            selector: #selector(checkAutomaticTiling), userInfo: nil, repeats: true)
        fallback.tolerance = 0.5
        tilingTimer = fallback
        scheduleTilingProbe()
    }

    @objc private func tilingWorkspaceChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.activeSpaceDidChangeNotification { automaticTiling.invalidateInventory() }
        scheduleTilingProbe()
    }

    private func scheduleTilingProbe(after delay: DispatchTimeInterval = .milliseconds(90)) {
        guard tilingProbe == nil, tilingTimer != nil, !palette.isVisible else { return }
        let probe = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.tilingProbe = nil
            self.checkAutomaticTiling()
        }
        tilingProbe = probe
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: probe)
    }

    @objc private func checkAutomaticTiling() {
        guard !tilingQueued, !palette.isVisible else { return }
        tilingQueued = true
        inTurn { [weak self] in
            guard let self else { return }
            defer { self.tilingQueued = false }
            if !self.palette.isVisible, self.defaults.bool(forKey: "automaticTiling"),
               self.automaticTiling.update(using: self.engine) {
                self.scheduleTilingProbe(after: .milliseconds(180))
            }
        }
    }

    private let preview = LayoutPreview()
    private let toast = Toast()
    private let picker = RoomPicker()
    private let welcome = Welcome()
    private var lastScreens: [CGRect] = []
    /// The displays the room was last laid out for, once macOS had settled.
    private var settledScreens: [CGRect] = []
    private var displayWork: DispatchWorkItem?
    private var registeredRoomKeys: [Int] = []
    /// The last deleted room and where it was in the list, for Undo.
    private var lastDeleted: (room: Room, index: Int)?
    private var paletteSnapshot: WindowEngine.Snapshot?
    /// The window work running now. Switching, saving, laying out after a display
    /// change and Mostrar todas as janelas run one at a time, in the order asked: two at once
    /// would interleave their moves, each hiding what the other just showed.
    private var windowWork: Task<Void, Never>?
    /// Parked windows from a previous run have been looked for (needs Accessibility).
    private var recovered = false
    private var iconCache: [String: NSImage] = [:]
    private let defaults = UserDefaults.standard
    private var rooms: [Room] = []
    private var loadError: String?

    private var currentRoomID: String? {
        get { defaults.string(forKey: "currentRoom") }
        set { defaults.set(newValue, forKey: "currentRoom") }
    }

    private var recency: [String: Date] {
        get { (defaults.dictionary(forKey: "roomRecency") as? [String: Double] ?? [:]).mapValues(Date.init(timeIntervalSince1970:)) }
        set { defaults.set(newValue.mapValues(\.timeIntervalSince1970), forKey: "roomRecency") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.onChange = { [weak self] in self?.changeSetting($0) }
        _ = updater   // starts the scheduled update checks
        applyDockPreference()
        installEditMenu()
        reloadRooms()
        setUpStatusItem()
        configureAutomaticTiling()

        palette.rooms = { [unowned self] in rooms }
        palette.loadError = { [unowned self] in loadError }
        palette.recency = { [unowned self] in recency }
        palette.currentRoomID = { [unowned self] in currentRoomID }
        palette.willShow = { [unowned self] in
            reloadRooms()
            recoverIfNeeded()
            paletteSnapshot = nil
            // Read the desk right after the panel appears, so opening it never waits on AX.
            DispatchQueue.main.async { [unowned self] in
                guard AX.isTrusted, palette.isVisible else { return }
                let snapshot = engine.snapshot()
                paletteSnapshot = snapshot
                palette.setDesktopWindows(engine.visibleTilingContext(snapshot, includingStrip: true))
                palette.refreshPreview()
            }
        }
        palette.onChoose = { [unowned self] room in inTurn { await self.walk(into: room) } }
        palette.onSave = { [unowned self] name in openPicker(name: name) }
        palette.layoutsForDesktop = { [unowned self] in engine.suggestedLayouts(in: $0, including: $1) }
        palette.suggestCombination = { [unowned self] in engine.suggestedCombination(in: $0) }
        palette.onArrange = { [unowned self] plan in arrangeDesktop(plan.kind, previewed: plan) }
        palette.onTest = { [unowned self] in openPicker(forTest: true) }
        picker.onDone = { [unowned self] choice in
            inTurn {
                // Behind the picker, find how small each app lets its window get, so the
                // room fits this screen on the first try.
                await self.engine.measureMinimums(of: choice.windows)
                self.picker.finishSaving(choice.session)
                await self.saveRoom(choice)
            }
        }
        picker.onTest = { [unowned self] selected in
            inTurn {
                let result = await self.engine.testAndRestore(selected)
                let title = result.moved > 0 && result.waiting == 0 ? L("Teste concluído", "Test complete") : L("Resultado do teste", "Test result")
                var detail = L("\(result.arranged) de \(result.planned) janelas chegaram ao layout. \(result.moved) mudaram de posição ou tamanho. \(result.restored) voltaram à geometria original.", "\(result.arranged) of \(result.planned) windows reached the layout. \(result.moved) changed position or size. \(result.restored) returned to their original positions and sizes.")
                if result.planned < selected.count {
                    detail += L(" \(selected.count - result.planned) não estavam disponíveis para um teste com restauração.", " \(selected.count - result.planned) were unavailable for a test with restoration.")
                }
                if result.waiting > 0 { detail += L(" \(result.waiting) aguardam nova tentativa em Mostrar todas as janelas.", " \(result.waiting) are pending. Try Show All Windows to restore them.") }
                self.defaults.set(detail, forKey: "lastWindowTrial")
                Log.file("Teste de janelas: selecionadas=\(selected.count) planejadas=\(result.planned) organizadas=\(result.arranged) movidas=\(result.moved) restauradas=\(result.restored) pendentes=\(result.waiting)")
                self.alert(title, detail)
            }
        }
        engine.claimedWindows = { [unowned self] room in
            Set(rooms.filter { $0.id != room.id }.flatMap { $0.windows.compactMap(\.windowID) })
        }
        picker.onNameSettled = { [unowned self] name in
            guard !name.isEmpty, rooms.allSatisfy({ Matcher.fold($0.name) != Matcher.fold(name) }),
                  let template = RoomTemplate.matching(name) else { return }
            picker.suggestAbout(template.about)
        }
        palette.onPreview = { [unowned self] room in showPreview(for: room) }
        palette.onLayoutChange = { [unowned self] room, kind in setLayout(kind, for: room) }
        palette.layoutFor = { [unowned self] room in room.layout(on: engine.activeScreenUUID()) }
        palette.nextLayout = { [unowned self] room, forward in
            // Step through exactly the layouts that fit here and look different; a
            // saved layout that's no longer among them counts as Auto.
            let current = room.layout(on: engine.activeScreenUUID())
            let choices = engine.layoutChoices(for: room, in: paletteSnapshot ?? engine.snapshot())
            guard choices.count > 1 else { return nil }
            let i = choices.firstIndex(of: current) ?? 0
            return choices[(i + (forward ? 1 : choices.count - 1)) % choices.count]
        }
        palette.onCancel = { [unowned self] in
            preview.hide()
            paletteSnapshot = nil
            scheduleTilingProbe()
        }

        palette.shortcutFor = { [unowned self] room in Room.withShortcuts(rooms).first { $0.value.id == room.id }?.key }
        palette.onAssignShortcut = { [unowned self] room, n in assignShortcut(n, to: room) }
        palette.onDelete = { [unowned self] room in deleteRoom(room) }
        palette.onUndo = { [unowned self] in
            if lastDeleted != nil {
                undoDelete()
            } else if engine.canUndoQuickLayout {
                palette.hide()
                undoQuickLayout()
            } else {
                return false
            }
            return true
        }
        picker.onDelete = { [unowned self] name in
            if let room = rooms.first(where: { Matcher.fold($0.name) == Matcher.fold(name) }) { deleteRoom(room) }
        }
        palette.onRemember = { [unowned self] room in
            palette.hide()
            rememberArrangement(of: room)
        }

        HotkeyCenter.shared.onPress = { [unowned self] in
            // A quick tap opens the search (Enter confirms); holding the keys and
            // moving with the arrows opens the selected space on release.
            if let key = HotkeyCenter.shared.current { palette.toggleOnRelease(key.flags) } else { palette.toggle() }
        }
        HotkeyCenter.shared.onRoomKey = { [unowned self] n in
            guard let room = Room.withShortcuts(rooms)[n] else { return }
            palette.hide()
            inTurn { await self.walk(into: room) }
        }
        registerRoomKeys()

        HotkeyCenter.shared.onArrangeKey = { [unowned self] in
            palette.hide()
            arrangeWithDefault()
        }
        HotkeyCenter.shared.registerArrangeKey(Shortcut(stored: defaults.dictionary(forKey: "arrangeShortcut")) ?? .arrangeDefault)

        HotkeyCenter.shared.onSnapKey = { [unowned self] i in perform(SnapBinding.all[i].command) }
        registerSnapKeys()

        // Plugging in (or unplugging) a monitor re-lays out the room you're in.
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        lastScreens = NSScreen.screens.map(\.frame)
        settledScreens = lastScreens
        let shortcut = savedPaletteShortcut
        if !HotkeyCenter.shared.register(shortcut) {
            let fallback = Shortcut.all.first { $0 != shortcut && HotkeyCenter.shared.register($0) }
            if fallback == nil { warnShortcutTaken(shortcut) }
        }

        // If Rooms quit unexpectedly with windows parked, bring them back now.
        recoverIfNeeded()
        // Until the first room exists, opening Rooms explains how to start.
        if ProcessInfo.processInfo.arguments.contains("--plano-settings") {
            openSettings()
        } else if !defaults.bool(forKey: "welcomed") || ProcessInfo.processInfo.arguments.contains("--plano-welcome") {
            showWelcome()
        } else if defaults.bool(forKey: "showInDock") {
            openSettings()
        }
        Log.app.info("Plano started with \(self.rooms.count) rooms")
    }

    /// A menu bar app has no menu of its own, and without one ⌘V, ⌘C, ⌘A and ⌘Z do
    /// nothing in its text fields. This menu is never shown; it only routes the keys.
    private func installEditMenu() {
        let edit = NSMenu(title: L("Editar", "Edit"))
        edit.addItem(withTitle: L("Desfazer", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Refazer", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Recortar", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copiar", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Colar", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Selecionar tudo", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: L("Editar", "Edit"), action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let main = NSMenu()
        let program = NSMenuItem(title: "Plano", action: nil, keyEquivalent: "")
        let actions = NSMenu(title: "Plano")
        actions.addItem(item(L("Configurações…", "Settings…"), #selector(openSettings), key: ","))
        actions.addItem(item(L("Buscar atualizações…", "Check for Updates…"), #selector(checkUpdates)))
        actions.addItem(item(L("Fechar janela", "Close Window"), #selector(closeActiveWindow), key: "w"))
        actions.addItem(withTitle: L("Encerrar Plano", "Quit Plano"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        program.submenu = actions
        main.addItem(program)
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if defaults.bool(forKey: "requestedWindowAccess") {
            AX.refreshTrust()
            recoverIfNeeded()
            if AX.isTrusted { welcome.updateAccess(true) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        tilingTimer?.invalidate()
        tilingProbe?.cancel()
        automaticTiling.reset()
        // Never leave a window off-screen after Rooms is gone.
        if AX.isTrusted { engine.restoreEverything(showApps: false) }
    }

    /// Runs `work` after whatever window work is already under way.
    private func inTurn(_ work: @escaping @MainActor () async -> Void) {
        let previous = windowWork
        windowWork = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    /// Brings back windows a crash left parked, as soon as Accessibility allows it
    /// (at launch, or later once the user has allowed it).
    private func recoverIfNeeded() {
        guard !recovered, AX.isTrusted else { return }
        recovered = true
        inTurn { [unowned self] in engine.recoverFromLastSession() }
    }

    // MARK: Rooms

    private func reloadRooms() {
        do {
            rooms = try RoomStore.loadOrSeed(at: RoomStore.defaultURL, seed: { [] })
            loadError = nil
            registerRoomKeys()   // rooms.json may have been edited by hand
        } catch {
            loadError = RoomStore.describe(error)
            Log.app.error("rooms.json: \(self.loadError ?? "", privacy: .public)")
        }
    }

    /// Writes the spaces. If the file on disk couldn't be read, it's set aside first:
    /// what's in it is still yours, and saving over it would lose every space.
    private func store(_ all: [Room]) throws {
        if loadError != nil, FileManager.default.fileExists(atPath: RoomStore.defaultURL.path) {
            let aside = try RoomStore.setAside(RoomStore.defaultURL)
            Log.file("Unreadable spaces file kept as \(aside.lastPathComponent)")
        }
        try RoomStore.save(all, to: RoomStore.defaultURL)
        loadError = nil
    }

    private func walk(into room: Room) async {
        // A room with nothing in it yet (the starter rooms) would hide every app and
        // show nothing: choose its windows instead.
        if room.windows.isEmpty, room.apps.isEmpty {
            preview.hide()
            openPicker(name: room.name)
            return
        }
        AX.refreshTrust()
        guard room.windows.isEmpty || AX.isTrusted else {
            preview.hide()
            askForAccessibility(reason: L("O Plano precisa acessar as janelas para abrir este espaço.", "Plano needs window access to open this space."))
            return
        }
        let report = await Switcher.walk(into: room, engine: engine)
        if let arranged = report.arranged, !room.windows.isEmpty {
            // Automatic tiling keeps the room as it was laid out instead of its own grid.
            let screens = ScreenInfo.all()
            for (index, screen) in screens.enumerated() {
                let here = arranged.frames.filter { Geometry.bestScreen(for: $0.1, among: screens.map(\.frame)) == index }
                if !here.isEmpty { automaticTiling.rememberManualLayout(here, on: screen) }
            }
            let placed = arranged.placed == 1 ? L("1 janela", "1 window") : L("\(arranged.placed) janelas", "\(arranged.placed) windows")
            let elsewhere = arranged.otherDesktop
            let missing = Set(arranged.missing).subtracting(elsewhere).sorted()
            var details: [String] = []
            // Say what stepped back, with the way to bring it all back right there.
            let (apps, others) = (arranged.hiddenApps, arranged.parked)
            if apps > 0 { details.append(apps == 1 ? L("1 app oculto", "1 app hidden") : L("\(apps) apps ocultos", "\(apps) apps hidden")) }
            if others > 0 { details.append(others == 1 ? L("1 outra janela guardada", "1 other window set aside") : L("\(others) outras janelas guardadas", "\(others) other windows set aside")) }
            if !elsewhere.isEmpty { details.append(L("Continuam em outra Mesa do macOS: ", "Still on another desktop: ") + elsewhere.joined(separator: ", ")) }
            if !missing.isEmpty { details.append(L("Janelas indisponíveis: ", "Unavailable windows: ") + missing.joined(separator: ", ")) }
            toast.show("\(room.name) · \(placed)", detail: details.isEmpty ? nil : details.joined(separator: " · "),
                       action: apps + others > 0 ? (L("Mostrar todas", "Show All"), { [unowned self] in showAll() }) : nil)
        }
        paletteSnapshot = nil
        // The windows have moved under the preview; let it fade away.
        preview.hide(animated: true, delay: 0.05)
        markCurrent(room)
        scheduleTilingProbe()
    }

    // MARK: Snapping

    private var snapKeysOn: Bool {
        get { defaults.object(forKey: "snapKeys") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "snapKeys") }
    }

    private func registerSnapKeys() {
        let refused = HotkeyCenter.shared.registerSnapKeys(snapKeysOn ? SnapBinding.all.map(\.shortcut) : [])
        if !refused.isEmpty { Log.file("Snap keys refused: " + refused.joined(separator: ", ")) }
    }

    private func perform(_ command: SnapCommand) {
        guard AX.isTrusted else {
            askForAccessibility(reason: L("O Plano precisa de acesso para mover e redimensionar janelas.", "Plano needs access to move and resize windows."))
            return
        }
        switch command {
        case .snap(let action): engine.snap(action)
        case .restore: engine.restoreFocused()
        case .display(let d): engine.moveFocusedToDisplay(d)
        }
    }

    @objc private func snapFromMenu(_ sender: NSMenuItem) {
        guard let i = sender.representedObject as? Int else { return }
        perform(SnapBinding.all[i].command)
    }

    // MARK: Direct keys and displays

    private func registerRoomKeys() {
        let digits = Room.withShortcuts(rooms).keys.sorted()
        guard digits != registeredRoomKeys else { return }
        registeredRoomKeys = digits
        let refused = HotkeyCenter.shared.registerRoomKeys(digits)
        if !refused.isEmpty { Log.file("Room keys refused: " + refused.map { "⌃⌥\($0)" }.joined(separator: ", ")) }
    }

    /// ⌘n in the palette: this room gets ⌃⌥n (and whichever room had it gives it up).
    private func assignShortcut(_ n: Int, to room: Room) {
        var all = rooms
        // The first time, make the automatic numbering explicit so nothing else moves.
        if !all.contains(where: { $0.shortcut != nil }) {
            for (key, r) in Room.withShortcuts(all) { if let i = all.firstIndex(where: { $0.id == r.id }) { all[i].shortcut = key } }
        }
        for i in all.indices where all[i].shortcut == n { all[i].shortcut = nil }
        guard let i = all.firstIndex(where: { $0.id == room.id }) else { return }
        all[i].shortcut = n
        do {
            try store(all)
            rooms = all
            registerRoomKeys()
            toast.show(L("\(room.name) agora abre com ⌃⌥\(n)", "\(room.name) now opens with ⌃⌥\(n)"))
        } catch {
            alert(L("Não foi possível salvar o atalho", "Couldn't save the shortcut"), error.localizedDescription)
        }
    }

    @objc private func screensChanged(_ note: Notification) {
        automaticTiling.invalidateInventory()
        scheduleTilingProbe()
        displaysChanged()
    }

    /// A display came or went. Wait until macOS settles, then lay out the room you're
    /// in for the biggest screen there is now.
    private func displaysChanged() {
        let screens = NSScreen.screens.map(\.frame)
        guard screens != lastScreens else { return }
        lastScreens = screens
        displayWork?.cancel()
        let work = DispatchWorkItem { [unowned self] in
            // Waking up or changing resolution drops and brings back the same displays:
            // nothing changed, so nothing moves.
            let now = NSScreen.screens.map(\.frame)
            guard now != settledScreens else { return }
            let difference = now.count - settledScreens.count
            settledScreens = now
            inTurn {
                // Read the room now, in turn: a switch queued before this may have changed it.
                guard AX.isTrusted, let room = self.rooms.first(where: { $0.id == self.currentRoomID }), !room.windows.isEmpty else { return }
                let result = await self.engine.relayout(room)
                guard result.placed > 0 else { return }
                self.toast.show(L("\(room.name) · organizado para \(result.screen)", "\(room.name) · arranged for \(result.screen)"),
                           detail: difference > 0 ? L("Um monitor foi conectado", "A display was connected")
                               : difference < 0 ? L("Um monitor foi desconectado", "A display was disconnected")
                               : L("A disposição dos monitores mudou", "The display setup changed"))
            }
        }
        displayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: Layout preview

    private func showPreview(for room: Room?) {
        guard let room, !room.windows.isEmpty, let snap = paletteSnapshot else {
            preview.hide()
            return
        }
        let placements = engine.plan(room, in: snap).placements
        guard !placements.isEmpty else {
            preview.hide()
            return
        }
        // Drawn back to front: the room's first windows end up on top, as they will for real.
        preview.show(placements.reversed().map { p in
            LayoutPreview.Card(
                id: p.window.windowID.map { String($0) } ?? "\(p.window.bundleID)|\(p.window.title)",
                rect: p.rect,
                icon: icon(for: p.window.bundleID),
                title: p.window.app.localizedName ?? p.slot.app ?? "",
                subtitle: p.window.title
            )
        }, avoiding: palette.frame)
    }

    private func setLayout(_ kind: LayoutKind, for room: Room) {
        guard let i = rooms.firstIndex(where: { $0.id == room.id }) else { return }
        var all = rooms
        // Remembered for the display you're on (Moom-style): Stack on the laptop can
        // coexist with Focus on the monitor.
        all[i].layoutByDisplay[engine.activeScreenUUID()] = kind
        do {
            try store(all)
            rooms = all
        } catch {
            Log.app.error("Could not save layout: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func icon(for bundleID: String) -> NSImage? {
        if let cached = iconCache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 48, height: 48)
        iconCache[bundleID] = image
        return image
    }

    private func markCurrent(_ room: Room) {
        currentRoomID = room.id
        var r = recency
        r[room.id] = Date()
        recency = r
        updateStatusTitle()
    }

    /// Opens the window picker. An existing room's windows start selected (in its
    /// order); for a new room, the windows you can see start selected.
    private func openPicker(name: String = "", forTest: Bool = false) {
        AX.refreshTrust()
        guard AX.isTrusted else {
            askForAccessibility(reason: L("O Plano precisa ler a lista de janelas abertas.", "Plano needs access to see open windows."))
            return
        }
        palette.hide()
        preview.hide()
        let windows = engine.windowsForPicking()
        let existing = rooms.first { Matcher.fold($0.name) == Matcher.fold(name) && !name.isEmpty }
        var preselected: [Int] = []
        if forTest {
            preselected = []
        } else if let existing, !existing.windows.isEmpty {
            let assignment = SlotMatcher.assign(slots: existing.windows, windows: windows.map(\.info), claimed: engine.claimedWindows(existing))
            preselected = existing.windows.indices.compactMap { assignment[$0] }
        } else {
            preselected = windows.indices.filter { i in
                let w = windows[i]
                return !w.app.isHidden && !w.isMinimized && !(w.windowID.map { engine.ledger.entries[$0] != nil } ?? false)
            }
        }
        // "morning", "deep work", "evening"… start from a template that already fills in
        // what the room is about.
        let template = existing == nil ? RoomTemplate.matching(name) : nil
        picker.show(windows: windows, name: existing?.name ?? template?.name ?? name,
                    about: existing?.about ?? template?.about ?? "", preselected: preselected, editing: existing != nil, testing: forTest)
    }

    /// Saves chosen windows as a room, new or existing (matched by name). `renaming` is
    /// the room's previous name when you edited it; the room keeps its id, so its
    /// shortcut and layouts come along.
    private func saveRoom(_ choice: RoomPicker.Choice) async {
        let (name, original, about, chosen) = (choice.name, choice.originalName, choice.about, choice.windows)
        var all = rooms
        // Only an edit (the picker opened on a room) changes an existing room; a new
        // room with a taken name is refused rather than overwriting it.
        let existing = original.isEmpty ? nil : all.firstIndex { Matcher.fold($0.name) == Matcher.fold(original) }
        if let clash = all.firstIndex(where: { Matcher.fold($0.name) == Matcher.fold(name) }), clash != existing {
            alert(L("Já existe um espaço chamado “\(all[clash].name)”", "There’s already a space called “\(all[clash].name)”"), L("Escolha outro nome ou edite o espaço existente.", "Choose another name or edit the existing space."))
            return
        }
        var base: Room
        if let i = existing {
            base = all[i]
            if base.name != name, let old = RoomTemplate.matching(base.name), base.aliases == old.aliases {
                // Renamed away from a template ("Morning"): its aliases and label no longer fit.
                let new = RoomTemplate.matching(name)
                base.aliases = new?.aliases ?? []
                if base.kind == old.kind { base.kind = new?.kind }
            }
            base.name = name
        } else {
            let template = RoomTemplate.matching(name)
            var new = Room(name: name, aliases: template?.aliases ?? [], kind: template?.kind)
            // A renamed room keeps its old id, so a new room can't just take the slug.
            var n = 2
            while all.contains(where: { $0.id == new.id }) { new.id = Room.slug(name) + "-\(n)"; n += 1 }
            new.about = about.isEmpty ? template?.about : about
            base = new
        }
        // The picker's numbers set the order; how the windows sit on screen sets the layout.
        var (room, reading) = engine.learn(base, windows: chosen, keepOrder: true)
        if choice.arrangement != .automatic {
            let split = choice.arrangement == .split ? (choice.width, choice.height) : nil
            let kind: LayoutKind = split == nil ? choice.arrangement.kind : .saved
            guard engine.applyPickerLayout(kind, split: split, to: &room) else {
                alert(L("Este layout não cabe no monitor", "This layout doesn't fit the display"), L("Escolha outro tamanho ou use o layout Automático.", "Choose a different size or use the Automatic layout."))
                return
            }
        }
        // Editing: what you wrote replaces the description, including clearing it.
        if existing != nil { room.about = about.isEmpty ? nil : about } else if !about.isEmpty { room.about = about }
        if let i = all.firstIndex(where: { $0.id == room.id }) { all[i] = room } else { all.append(room) }
        do {
            try store(all)
            rooms = all
            updateStatusTitle()
            registerRoomKeys()
            Log.file("Salvo: \(room.name): " + room.windows.map { "\($0.app ?? $0.bundleID) “\($0.title)”" }.joined(separator: ", "))
            let count = room.windows.count == 1 ? L("1 janela", "1 window") : L("\(room.windows.count) janelas", "\(room.windows.count) windows")
            let key = HotkeyCenter.shared.current?.label ?? "⌥ Space"
            // You walk into the room you just made: its windows come to this display
            // and lay out, and everything else steps back, as on any switch.
            markCurrent(room)
            _ = await Switcher.walk(into: room, engine: engine)
            toast.show(L("Salvo: \(room.name) · \(count)", "Saved: \(room.name) · \(count)"),
                       detail: (choice.arrangement == .automatic ? layoutPhrase(reading) : L("Layout escolhido", "Selected layout")) + L(" · Mudar layout: \(key), depois Tab", " · Change layout: \(key), then Tab"))
        } catch {
            alert(L("Não foi possível salvar o espaço", "Couldn't save the space"), error.localizedDescription)
        }
    }

    /// Remembers how the room's windows are arranged right now (⌘S in the palette, or
    /// the menu): the closest layout, tidied, or your own arrangement exactly.
    private func rememberArrangement(of room: Room) {
        guard AX.isTrusted else { askForAccessibility(reason: L("O Plano precisa ler a posição das janelas.", "Plano needs access to read window positions.")); return }
        let windows = engine.openWindows(of: room)
        guard !windows.isEmpty else {
            toast.show(L("Nenhuma janela de \(room.name) está aberta", "No windows from \(room.name) are open"), detail: L("Abra e organize as janelas antes de salvar o layout.", "Open and arrange the windows before saving the layout."))
            return
        }
        let (updated, reading) = engine.learn(room, windows: windows, keepOrder: false)
        var all = rooms
        guard let i = all.firstIndex(where: { $0.id == room.id }) else { return }
        all[i] = updated
        do {
            try store(all)
            rooms = all
            toast.show(L("\(room.name) · layout salvo", "\(room.name) · layout saved"), detail: layoutPhrase(reading) + L(" neste monitor", " on this display"))
        } catch {
            alert(L("Não foi possível salvar o layout", "Couldn't save the layout"), error.localizedDescription)
        }
    }

    /// Removes a room. Its windows stay exactly where they are; Undo brings it back.
    private func deleteRoom(_ room: Room) {
        var all = rooms
        guard let i = all.firstIndex(where: { $0.id == room.id }) else { return }
        all.remove(at: i)
        do {
            try store(all)
            rooms = all
            lastDeleted = (room, i)
            if currentRoomID == room.id { currentRoomID = nil; updateStatusTitle() }
            registerRoomKeys()
            Log.file("Deleted room \(room.name)")
            toast.show(L("“\(room.name)” excluído", "Deleted “\(room.name)”"), detail: L("As janelas continuam abertas. Use ⌘Z na paleta para desfazer.", "The windows stay open. Use ⌘Z in the palette to undo."))
        } catch {
            alert(L("Não foi possível excluir o espaço", "Couldn't delete the space"), error.localizedDescription)
        }
    }

    @objc private func undoDelete() {
        guard let (deleted, index) = lastDeleted else { return }
        var room = deleted
        var all = rooms
        // A space made since then may have taken its id or its direct key.
        let id = room.id
        var n = 2
        while all.contains(where: { $0.id == room.id }) { room.id = "\(id)-\(n)"; n += 1 }
        if all.contains(where: { $0.shortcut != nil && $0.shortcut == room.shortcut }) { room.shortcut = nil }
        all.insert(room, at: min(index, all.count))
        do {
            try store(all)
            rooms = all
            lastDeleted = nil
            registerRoomKeys()
            toast.show(L("“\(room.name)” restaurado", "“\(room.name)” restored"))
        } catch {
            alert(L("Não foi possível restaurar o espaço", "Couldn't restore the space"), error.localizedDescription)
        }
    }

    private func layoutPhrase(_ r: Arrangement.Reading) -> String {
        switch r.kind {
        case .mine: L("Meu layout ajustado à grade", "My layout aligned to the grid")
        case .saved: L("Layout original preservado", "Original layout preserved")
        case .auto: L("Organizado para caber na tela", "Arranged to fit the screen")
        default: L("Ajustado ao layout \(r.kind.localizedTitle)", "Adjusted to the \(r.kind.localizedTitle) layout")
        }
    }

    private func askForAccessibility(reason: String) {
        let a = NSAlert()
        a.messageText = L("Acesso às janelas", "Window Access")
        a.informativeText = L("\(reason)\n\nEm \(AX.permissionLocation), use Adicionar para selecionar o Plano em Aplicativos. Depois volte ao Plano e tente de novo.", "\(reason)\n\nIn \(AX.permissionLocation), use Add to select Plano in Applications. Then return to Plano and try again.")
        a.addButton(withTitle: L("Abrir Ajustes", "Open System Settings"))
        a.addButton(withTitle: L("Agora não", "Not Now"))
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn {
            allowAccessibility()
        }
    }

    private func alert(_ title: String, _ message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: "OK")
        NSApp.activate()
        a.runModal()
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = StatusIcon.doorway()
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.setAccessibilityLabel("Plano")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusTitle()
    }

    private func updateStatusTitle() {
        let name = rooms.first { $0.id == currentRoomID }?.name
        let showName = defaults.object(forKey: "showSpaceName") as? Bool ?? true
        statusItem.button?.title = showName ? name.map { " \($0)" } ?? "" : ""
        statusItem.button?.toolTip = name.map { "Plano · \($0)" } ?? "Plano"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        reloadRooms()
        recoverIfNeeded()
        menu.removeAllItems()

        if !AX.isTrusted { menu.addItem(item(L("Configurar acesso às janelas…", "Set Up Window Access…"), #selector(allowAccessibility))) }
        let open = item(L("Mesa atual e espaços…", "Current Desktop and Spaces…"), #selector(openPalette))
        open.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        menu.addItem(open)
        let arrangeKey = HotkeyCenter.shared.currentArrange
        let arrangeNow = item(L("Organizar mesa", "Arrange Desktop"), #selector(arrangeWithDefault), key: arrangeKey?.menuKey ?? "")
        arrangeNow.keyEquivalentModifierMask = arrangeKey?.flags ?? []
        arrangeNow.image = StatusIcon.layout(.columns)
        menu.addItem(arrangeNow)
        let layouts = NSMenu()
        let presets: [(String, StatusIcon.Pattern, LayoutKind)] = [
            (L("Principal à esquerda", "Main on the left"), .main, .focus),
            (L("Colunas", "Columns"), .columns, .columns),
            (LayoutKind.rows.localizedTitle, .rows, .rows),
            (L("Grade", "Grid"), .grid, .grid),
        ]
        for (label, pattern, layout) in presets {
            let entry = item(label, #selector(applyQuickLayout(_:)))
            entry.image = StatusIcon.layout(pattern)
            entry.representedObject = layout.rawValue
            layouts.addItem(entry)
        }
        layouts.addItem(.separator())
        let tiling = item(L("Mosaico automático", "Automatic Tiling"), #selector(toggleAutomaticTiling))
        tiling.state = defaults.bool(forKey: "automaticTiling") ? .on : .off
        layouts.addItem(tiling)
        if tiling.state == .on, let window = engine.focusedWindow(), window.windowID != nil,
           AX.canTile(window.element) {
            let title = automaticTiling.isFloating(window)
                ? L("Incluir esta janela no mosaico", "Include This Window in Tiling")
                : L("Deixar esta janela fora do mosaico", "Exclude This Window from Tiling")
            let entry = item(title, #selector(toggleFloatingWindow(_:)))
            entry.representedObject = window
            layouts.addItem(entry)
        }
        addSubmenu(layouts, titled: L("Layouts rápidos", "Quick Layouts"), to: menu)
        if engine.canUndoQuickLayout { menu.addItem(item(L("Desfazer organização", "Undo Arrangement"), #selector(undoQuickLayout))) }

        menu.addItem(.separator())
        menu.addItem(item(L("Novo espaço…", "New Space…"), #selector(newRoom), key: "n"))
        if let loadError {
            let problem = NSMenuItem(title: loadError, action: nil, keyEquivalent: "")
            problem.isEnabled = false
            menu.addItem(problem)
        } else {
            let keys = Room.withShortcuts(rooms)
            for room in rooms {
                let n = keys.first { $0.value.id == room.id }?.key
                let entry = item(room.name, #selector(chooseRoom(_:)), key: n.map(String.init) ?? "")
                entry.keyEquivalentModifierMask = [.control, .option]
                entry.representedObject = room.id
                entry.state = room.id == currentRoomID ? .on : .off
                entry.image = roomMenuIcon(room)
                // Opening this space will launch what's closed: say so before the click.
                if #available(macOS 14.4, *) {
                    var seen = Set<String>()
                    let apps = (room.windows.map(\.bundleID) + room.apps.map(\.bundleID)).filter { seen.insert($0).inserted }
                    let running = apps.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }.count
                    if running < apps.count {
                        entry.subtitle = L("\(running) de \(apps.count) apps abertos", "\(running) of \(apps.count) apps open")
                    }
                }
                menu.addItem(entry)
            }
        }
        menu.addItem(.separator())
        menu.addItem(item(L("Mostrar todas as janelas", "Show All Windows"), #selector(showAll)))
        menu.addItem(.separator())
        menu.addItem(item(L("Configurações…", "Settings…"), #selector(openSettings), key: ","))

        let tools = NSMenu()
        if rooms.contains(where: { $0.id == currentRoomID }) {
            tools.addItem(item(L("Editar janelas do espaço ativo…", "Edit Windows in the Active Space…"), #selector(editCurrent)))
            tools.addItem(item(L("Salvar layout do espaço ativo", "Save the Active Space Layout"), #selector(rememberCurrent)))
        }
        if let deleted = lastDeleted { tools.addItem(item(L("Restaurar “\(deleted.room.name)”", "Restore “\(deleted.room.name)”"), #selector(undoDelete))) }
        let snapMenu = NSMenu()
        for (i, binding) in SnapBinding.all.enumerated() {
            if [4, 8, 13, 15, 16].contains(i) { snapMenu.addItem(.separator()) }
            let entry = item(binding.command.title, #selector(snapFromMenu(_:)), key: binding.menuKey)
            entry.keyEquivalentModifierMask = binding.menuModifiers
            entry.representedObject = i
            snapMenu.addItem(entry)
        }
        addSubmenu(snapMenu, titled: L("Ajustar janela ativa", "Arrange Active Window"), to: tools)
        // Diagnostics are for support: they only show when the menu is opened holding ⌥.
        if NSEvent.modifierFlags.contains(.option) {
            tools.addItem(item(L("Testar janelas…", "Test Windows…"), #selector(testWindows)))
            if defaults.string(forKey: "lastWindowTrial") != nil {
                tools.addItem(item(L("Resultado do último teste…", "Last Test Result…"), #selector(showLastTrial)))
            }
            tools.addItem(item(L("Abrir arquivo dos espaços…", "Open Spaces File…"), #selector(editRooms)))
        }
        tools.addItem(item(L("Buscar atualizações…", "Check for Updates…"), #selector(checkUpdates)))
        tools.addItem(item(L("Primeiros passos…", "Getting Started…"), #selector(showWelcome)))
        tools.addItem(item(L("Sobre o Plano…", "About Plano…"), #selector(aboutPlano)))
        addSubmenu(tools, titled: L("Ferramentas", "Tools"), to: menu)
        menu.addItem(item(L("Encerrar Plano", "Quit Plano"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    private func roomMenuIcon(_ room: Room) -> NSImage {
        var seen = Set<String>()
        let icons = (room.windows.map(\.bundleID) + room.apps.map(\.bundleID))
            .filter { seen.insert($0).inserted }.prefix(3).compactMap { icon(for: $0) }
        guard !icons.isEmpty else { return StatusIcon.doorway() }
        return NSImage(size: CGSize(width: 18 + (icons.count - 1) * 11, height: 18), flipped: false) { _ in
            for (index, icon) in icons.enumerated() {
                icon.draw(in: CGRect(x: index * 11, y: 0, width: 18, height: 18))
            }
            return true
        }
    }

    private func addSubmenu(_ submenu: NSMenu, titled title: String, to menu: NSMenu) {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.submenu = submenu
        menu.addItem(entry)
    }

    private func item(_ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = target ?? self
        return entry
    }

    @objc private func closeActiveWindow() {
        NSApp.keyWindow?.performClose(nil)
    }

    private var settingsState: SettingsWindow.State {
        SettingsWindow.State(
            language: .current,
            opensAtLogin: SMAppService.mainApp.status == .enabled,
            showsInDock: defaults.bool(forKey: "showInDock"),
            showsSpaceName: defaults.object(forKey: "showSpaceName") as? Bool ?? true,
            shortcut: HotkeyCenter.shared.current ?? savedPaletteShortcut,
            arrangeShortcut: HotkeyCenter.shared.currentArrange ?? .arrangeDefault,
            defaultLayouts: [2, 3, 4].map(defaultLayout(for:)),
            automaticTiling: defaults.bool(forKey: "automaticTiling"),
            snapKeys: snapKeysOn,
            respectsStageManager: StageManager.respectsStrip
        )
    }

    @objc private func openSettings() {
        palette.hide()
        settings.show(settingsState)
    }

    private func changeLanguage(_ language: InterfaceLanguage) {
        guard language != .current else { return }
        let confirm = NSAlert()
        confirm.messageText = L("Alterar idioma do Plano?", "Change Plano’s language?")
        confirm.informativeText = L("O Plano será reaberto em \(language.name).", "Plano will reopen in \(language.name).")
        confirm.addButton(withTitle: L("Alterar e reabrir", "Change and Reopen"))
        confirm.addButton(withTitle: L("Cancelar", "Cancel"))
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        inTurn { [unowned self] in
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = ["-c", """
                for attempt in $(/usr/bin/jot 80); do
                    if ! kill -0 "$1" 2>/dev/null; then
                        exec /usr/bin/open -g "$2" --args "$3"
                    fi
                    /bin/sleep 0.1
                done
                """, "plano-reopen", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, "--plano-settings"]
            do {
                try launcher.run()
                defaults.set(language.rawValue, forKey: InterfaceLanguage.preferenceKey)
                NSApp.terminate(nil)
            } catch {
                alert(L("Não foi possível reabrir o Plano", "Could Not Reopen Plano"), error.localizedDescription)
            }
        }
    }

    private func applyDockPreference() {
        NSApp.setActivationPolicy(defaults.bool(forKey: "showInDock") ? .regular : .accessory)
    }

    private func changeSetting(_ change: SettingsWindow.Change) {
        switch change {
        case .language(let language):
            changeLanguage(language)
        case .login(let open):
            do {
                if open { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                alert(L("Não foi possível mudar a abertura automática", "Couldn't change opening at login"),
                      L("Confira Ajustes do Sistema → Geral → Itens de Início. ", "Check System Settings → General → Login Items. ") + error.localizedDescription)
            }
        case .dock(let show):
            defaults.set(show, forKey: "showInDock")
            applyDockPreference()
        case .spaceName(let show):
            defaults.set(show, forKey: "showSpaceName")
            updateStatusTitle()
        case .shortcut(let shortcut):
            setShortcut(shortcut)
        case .arrangeShortcut(let shortcut):
            setArrangeShortcut(shortcut)
        case .recording(let recording):
            if recording { HotkeyCenter.shared.suspendForRecording() } else { HotkeyCenter.shared.resumeAfterRecording() }
            return
        case .defaultLayout(let count, let kind):
            defaults.set(kind.rawValue, forKey: "defaultLayout\(count)")
        case .tiling(let enable):
            if enable != defaults.bool(forKey: "automaticTiling") { toggleAutomaticTiling() }
        case .snapKeys(let enable):
            snapKeysOn = enable
            registerSnapKeys()
        case .stageManager(let respect):
            defaults.set(respect, forKey: StageManager.preferenceKey)
            scheduleTilingProbe()
        }
        settings.refresh(settingsState)
    }

    /// The layout chosen in Settings for a desk with 2, 3, or 4 and more windows.
    private func defaultLayout(for count: Int) -> LayoutKind {
        let slot = min(max(count, 2), 4)
        let fallback: LayoutKind = slot == 2 ? .columns : slot == 3 ? .focus : .grid
        return defaults.string(forKey: "defaultLayout\(slot)").flatMap(LayoutKind.init(rawValue:)) ?? fallback
    }

    /// ⌃⌥O (or the menu): arranges the visible windows of the display under the
    /// pointer with the layout chosen for that many windows. When it doesn't fit,
    /// the first layout that does is used instead.
    @objc private func arrangeWithDefault() {
        AX.refreshTrust()
        guard AX.isTrusted else { askForAccessibility(reason: L("Ajustar as janelas abertas.", "Arrange open windows.")); return }
        guard let desktop = engine.visibleTilingContext(engine.snapshot()), !desktop.windows.isEmpty else {
            toast.show(L("Nenhuma janela para organizar", "No windows to arrange"), detail: L("Deixe as janelas à vista neste monitor", "Keep the windows in view on this display"))
            return
        }
        let wanted = defaultLayout(for: desktop.windows.count)
        let fitting = engine.suggestedLayouts(in: desktop, including: desktop.ids)
        if let plan = fitting.first(where: { $0.kind == wanted }) ?? fitting.first {
            arrangeDesktop(plan.kind, previewed: plan)
        } else {
            arrangeDesktop(wanted)
        }
    }

    @objc private func applyQuickLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = LayoutKind(rawValue: raw) else { return }
        arrangeDesktop(kind)
    }

    private func arrangeDesktop(_ kind: LayoutKind, previewed: WindowEngine.DesktopLayout? = nil) {
        AX.refreshTrust()
        guard AX.isTrusted else { askForAccessibility(reason: L("Ajustar as janelas abertas.", "Arrange open windows.")); return }
        inTurn { [unowned self] in
            let result = await engine.arrangeVisibleWindows(kind, previewed: previewed,
                                                           didPlace: automaticTiling.rememberManualLayout)
            switch result {
            case .applied(let count):
                toast.show(L("Layout aplicado", "Layout Applied"),
                           detail: count == 1 ? L("1 janela organizada", "1 window arranged") : L("\(count) janelas organizadas", "\(count) windows arranged"),
                           action: (L("Desfazer", "Undo"), { [unowned self] in undoQuickLayout() }))
            case .unchanged:
                toast.show(L("As janelas já estão nesse layout", "The windows are already in this layout"), detail: "")
            case .unavailable:
                toast.show(L("Layout indisponível", "Layout Unavailable"), detail: kind == .rows
                           ? L("As janelas precisam de mais altura neste monitor", "The windows need more room vertically on this display")
                           : L("Escolha outro layout para as janelas deste monitor", "Choose a different layout for this display"))
            case .desktopChanged:
                toast.show(L("As janelas da mesa mudaram", "The desktop windows have changed"), detail: L("Reabra a paleta para atualizar a prévia", "Reopen the palette to update the preview"))
            case .couldNotFit:
                toast.show(L("Uma janela não coube no layout", "A window did not fit the layout"), detail: L("As posições anteriores foram restauradas", "Previous positions were restored"))
            case .restorationIncomplete:
                toast.show(L("Uma janela não voltou à posição anterior", "A window could not be restored"), detail: L("Tente Desfazer organização no menu do Plano", "Try Undo Arrangement from the Plano menu"))
            }
        }
    }

    @objc private func undoQuickLayout() {
        inTurn { [unowned self] in
            let order = engine.tilingUndoOrder
            let pending = await engine.undoQuickLayout(didPlace: automaticTiling.rememberExternalPlacement)
            if pending > 0 {
                toast.show(L("Restauração pendente", "Restoration Pending"), detail: L("Tente Desfazer organização de novo quando as janelas estiverem acessíveis", "Try Undo Arrangement again when the windows are accessible"))
            } else if let order {
                automaticTiling.restoreOrder(order.ids, on: order.screen)
            }
        }
    }

    @objc private func checkUpdates() {
        if let updater {
            NSApp.activate()
            updater.checkForUpdates(nil)
            return
        }
        guard !checkingUpdates else { return }
        checkingUpdates = true
        Task {
            defer { checkingUpdates = false }
            let alert = NSAlert()
            let configured = Bundle.main.object(forInfoDictionaryKey: "PlanoUpdateFeedURL") as? String
            let feed = configured.flatMap { URL(string: $0) } ?? UpdateChannel.localFolder.appendingPathComponent("latest.json")
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            var target: URL?
            do {
                guard let installed = Int(build) else { throw URLError(.cannotParseResponse) }
                if let release = try await UpdateChannel.available(at: feed, installedBuild: installed) {
                    alert.messageText = L("Plano " + release.version + " disponível", "Plano " + release.version + " is available")
                    target = URL(string: release.download.absoluteString, relativeTo: feed)?.absoluteURL
                    alert.addButton(withTitle: L("Abrir pacote", "Open Package"))
                    alert.addButton(withTitle: L("Depois", "Later"))
                } else {
                    alert.messageText = L("Você está na versão mais recente deste canal.", "You’re using the latest version on this channel.")
                }
            } catch {
                alert.messageText = L("Não foi possível verificar atualizações.", "Couldn’t check for updates.")
                alert.informativeText = error.localizedDescription
            }
            if feed.isFileURL {
                alert.informativeText += L("\nCanal local deste Mac. O canal online ainda não foi publicado.", "\nLocal channel on this Mac. The online channel hasn’t been published yet.")
            }
            if alert.buttons.isEmpty { alert.addButton(withTitle: "OK") }
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn, let target { NSWorkspace.shared.open(target) }
        }
    }

    @objc private func aboutPlano() {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Plano"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        alert.informativeText = L("Versão \(version) · Organizador de janelas para macOS\n\nFeito por Douglas Sant'ana 🇧🇷", "Version \(version) · Window manager for macOS\n\nMade by Douglas Sant'ana 🇧🇷")
        alert.addButton(withTitle: L("Fechar", "Close"))
        alert.addButton(withTitle: "Instagram · @dougsan")
        let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt")
        if license != nil { alert.addButton(withTitle: L("Licença", "License")) }
        NSApp.activate()
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            if let profile = URL(string: "https://www.instagram.com/dougsan/") { NSWorkspace.shared.open(profile) }
        case .alertThirdButtonReturn:
            if let license { NSWorkspace.shared.open(license) }
        default:
            break
        }
    }

    @objc private func openPalette() { palette.show() }

    @objc private func showWelcome() {
        AX.refreshTrust()
        welcome.show(shortcut: HotkeyCenter.shared.current?.label ?? Shortcut.controlOptionP.label,
                     needsAccess: !AX.isTrusted,
                     onAllow: { [unowned self] in allowAccessibility() },
                     onCheck: { [unowned self] in
                         AX.refreshTrust()
                         recoverIfNeeded()
                         return AX.isTrusted
                     },
                     onArrange: { [unowned self] in
                         defaults.set(true, forKey: "welcomed")
                         arrangeDesktop(.columns)
                     },
                     onStart: { [unowned self] in
                         defaults.set(true, forKey: "welcomed")
                         palette.show()
                     })
    }

    @objc private func chooseRoom(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let room = rooms.first(where: { $0.id == id }) else { return }
        inTurn { await self.walk(into: room) }
    }

    @objc private func showAll() {
        // In turn, so a switch queued before it can't mark its room current afterwards.
        inTurn { [unowned self] in
            engine.restoreEverything()
            currentRoomID = nil
            updateStatusTitle()
        }
    }

    @objc private func newRoom() { openPicker() }

    @objc private func testWindows() { openPicker(forTest: true) }

    @objc private func showLastTrial() {
        guard let detail = defaults.string(forKey: "lastWindowTrial") else { return }
        alert(L("Resultado do último teste", "Last Test Result"), detail)
    }

    @objc private func rememberCurrent() {
        guard let current = rooms.first(where: { $0.id == currentRoomID }) else { return }
        rememberArrangement(of: current)
    }

    @objc private func editCurrent() {
        guard let current = rooms.first(where: { $0.id == currentRoomID }) else { return }
        openPicker(name: current.name)
    }

    @objc private func allowAccessibility() {
        defaults.set(true, forKey: "requestedWindowAccess")
        if !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) {
            AX.requestTrust()
        }
        AX.openAccessibilitySettings()
    }

    @objc private func editRooms() {
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([RoomStore.defaultURL], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The palette shortcut recorded in Settings, or the one picked in older versions.
    private var savedPaletteShortcut: Shortcut {
        Shortcut(stored: defaults.dictionary(forKey: "paletteShortcut")) ?? Shortcut.named(defaults.string(forKey: "shortcut"))
    }

    /// A recorded shortcut can't be one Plano already uses for something else.
    private func ownUse(of shortcut: Shortcut, besides other: Shortcut?) -> String? {
        if shortcut == other { return L("outro comando do Plano", "another Plano command") }
        if shortcut.isRoomKey { return L("os espaços salvos", "saved spaces") }
        if snapKeysOn, SnapBinding.all.contains(where: { $0.shortcut == shortcut }) { return L("os atalhos para ajustar janelas", "the window arrangement shortcuts") }
        return nil
    }

    private func warnOwnUse(_ shortcut: Shortcut, _ use: String) {
        alert(L("O Plano já usa \(shortcut.label)", "Plano already uses \(shortcut.label)"),
              L("Esse atalho é de: \(use). Escolha outra combinação.", "That shortcut belongs to: \(use). Choose another combination."))
    }

    private func setShortcut(_ shortcut: Shortcut) {
        let previous = HotkeyCenter.shared.current ?? savedPaletteShortcut
        if previous == shortcut { return }
        if let use = ownUse(of: shortcut, besides: HotkeyCenter.shared.currentArrange) { warnOwnUse(shortcut, use); return }
        if HotkeyCenter.shared.register(shortcut) {
            defaults.set(shortcut.stored, forKey: "paletteShortcut")
        } else {
            warnShortcutTaken(shortcut)
            HotkeyCenter.shared.register(previous)
        }
    }

    private func setArrangeShortcut(_ shortcut: Shortcut) {
        let previous = HotkeyCenter.shared.currentArrange ?? .arrangeDefault
        if previous == shortcut { return }
        if let use = ownUse(of: shortcut, besides: HotkeyCenter.shared.current) { warnOwnUse(shortcut, use); return }
        if HotkeyCenter.shared.registerArrangeKey(shortcut) {
            defaults.set(shortcut.stored, forKey: "arrangeShortcut")
        } else {
            warnShortcutTaken(shortcut)
            HotkeyCenter.shared.registerArrangeKey(previous)
        }
    }

    private func warnShortcutTaken(_ shortcut: Shortcut) {
        let alert = NSAlert()
        alert.messageText = L("O atalho \(shortcut.label) já está em uso", "The \(shortcut.label) shortcut is already in use")
        alert.informativeText = L("Escolha outro atalho nas Configurações do Plano.", "Choose another shortcut in Plano Settings.")
        NSApp.activate()
        alert.runModal()
    }
}
