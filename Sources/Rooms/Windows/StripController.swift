import AppKit
import QuartzCore
import RoomsCore

/// The scrolling strip on real windows: one `ScrollStrip` per display, kept in step
/// with the windows that open, close and take focus, and moved without shrinking any.
///
/// Every window's own frame is written down before it is first moved, and comes back
/// when the strip is turned off, when Plano quits, or on the next launch after a crash.
@MainActor
final class StripController: NSObject {
    typealias ID = CGWindowID

    /// What survives Plano closing: where windows were, and the order of the strips.
    private struct Saved: Codable {
        var homes = RestLedger()
        var strips: [String: ScrollStrip] = [:]
    }

    private static let file = RestLedger.defaultURL.deletingLastPathComponent().appending(path: "strip.json")

    /// Runs window work after whatever is already under way (set by the app).
    var inTurn: (@escaping @MainActor () async -> Void) -> Void = { _ in }
    /// The palette is up: leave the windows still.
    var isPaused: () -> Bool = { false }
    /// Width for windows that open while the strip is on.
    var newShare: () -> Double = { 0.5 }
    /// The width an app's windows last had on this display's strip, and where a new one
    /// is noted. `full` is the width of a column that fills the display.
    var knownShare: (_ bundleID: String, _ display: String, _ full: CGFloat) -> Double? = { _, _, _ in nil }
    var noteShare: (_ bundleID: String, _ share: Double, _ display: String, _ full: CGFloat) -> Void = { _, _, _, _ in }
    #if DEBUG
    /// Development builds can keep the strip to one app: `--args -stripOnly <bundle id>`.
    var onlyBundle = UserDefaults.standard.string(forKey: "stripOnly")
    #else
    private let onlyBundle: String? = nil
    #endif

    private(set) var isOn = false { didSet { updateGestureAreas() } }
    private let engine: WindowEngine
    private let mover = WindowMover()
    private let observer = TilingWindowObserver()
    private let gestures = StripGestures()
    private let tabs = StripTabs()
    let pill = StripPill()
    private let dragPreview = TilingDragPreview()

    private var strips: [String: ScrollStrip] = [:] { didSet { updateGestureAreas() } }
    private var homes = RestLedger()
    private var screens: [ScreenInfo] = [] { didSet { updateGestureAreas() } }
    private var live: [ID: LiveWindow] = [:]
    /// Sizes apps turned out to insist on.
    private var learned: [ID: CGSize] = [:]
    /// Windows that came back bigger than asked, waiting for a second look.
    private var doubted: Set<ID> = []
    private var floating: [ID: pid_t] = [:]
    private var history: [(display: String, strip: ScrollStrip)] = []

    init(engine: WindowEngine) {
        self.engine = engine
        super.init()
        let saved = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        homes = saved?.homes ?? RestLedger()
        strips = saved?.strips ?? [:]
    }

    // MARK: On and off

    private var timer: Timer?
    private var probe: DispatchWorkItem?
    private var queued = false
    private var monitors: [Any] = []
    private static let workspaceEvents = [
        NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
        NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
    ]

    func start(fingers: Int, sideWheel: Bool) {
        guard !isOn else { return }
        isOn = true
        desk = nil
        needsInventory = true
        for name in Self.workspaceEvents {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        observer.onChange = { [weak self] in self?.scheduleSync() }
        observer.onFocus = { [weak self] in self?.focusMoved() }
        watchMouse()
        gestures.onBegin = { [weak self] in self?.swipeBegan(at: $0) }
        gestures.onMove = { [weak self] in self?.swiped($0) }
        gestures.onEnd = { [weak self] in self?.swipeEnded($0, lean: $1) }
        gestures.onStep = { [weak self] point, step in self?.wheel(step, at: point) }
        gestures.start(fingers: fingers, sideWheel: sideWheel)
        let timer = Timer.scheduledTimer(timeInterval: 2.5, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        self.timer = timer
        scheduleSync()
        Log.file("Strip on")
    }

    func setGestures(fingers: Int, sideWheel: Bool) { if isOn { gestures.start(fingers: fingers, sideWheel: sideWheel) } }

    /// Lets go of the windows; each returns to the frame it had before the strip.
    func stop(forgetOrder: Bool) {
        guard isOn else { return }
        isOn = false
        timer?.invalidate(); timer = nil
        probe?.cancel(); probe = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        observer.reset()
        gestures.stop()
        settleNow()
        tabs.hide()
        pill.hide()
        dragPreview.hide()
        if forgetOrder { strips = [:]; floating = [:]; history = [] }
        restoreHomes(windows: Array(live.values))
        live = [:]
        learned = [:]
        doubted = []
        Log.file("Strip off; \(homes.entries.count) windows still waiting to return")
    }

    /// After a crash with the strip on, or when some window didn't come back.
    func recover() {
        guard !isOn, !homes.entries.isEmpty else { return }
        restoreHomes(windows: engine.inventory())
    }

    private func restoreHomes(windows: [LiveWindow]) {
        let displays = ScreenInfo.all().map(\.visible)
        // Windows of other stages or desktops aren't in `live`; look for them too.
        let missing = Set(homes.entries.keys).subtracting(windows.compactMap(\.windowID))
        let all = missing.isEmpty ? windows : windows + engine.inventory().filter { missing.contains($0.windowID ?? 0) }
        for window in all {
            guard let id = window.windowID, let home = homes.entries[id], home.bundleID == window.bundleID,
                  !window.app.isTerminated else { continue }
            // Set aside by a saved space: that record has the same way back.
            if engine.ledger.entries[id] != nil { homes.entries[id] = nil; continue }
            let target = Geometry.keptOnScreen(home.savedFrame, screens: displays)
            engine.move(window, to: target)
            if let now = AX.frame(window.element), abs(now.minX - target.minX) <= 16, abs(now.minY - target.minY) <= 16 {
                homes.entries[id] = nil
            }
        }
        let existing = Self.existingWindows()
        homes.entries = homes.entries.filter { existing.contains($0.key) }
        save()
    }

    /// Where a window belongs when the strip lets go of it.
    func home(of id: ID) -> CGRect? { isOn ? homes.entries[id]?.savedFrame : nil }

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(homes: homes, strips: strips)).write(to: Self.file, options: .atomic)
            return true
        } catch {
            Log.file("Could not save the strip: \(error.localizedDescription)")
            return false
        }
    }

    private static func existingWindows() -> Set<ID> {
        let rows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(rows.compactMap { $0[kCGWindowNumber as String] as? ID })
    }

    // MARK: Keeping up with the desk

    private struct Desk: Equatable {
        var displays: [CGRect]
        var windows: Set<ID>
    }

    private var desk: Desk?
    private var needsInventory = true
    private var retryAt: TimeInterval?
    private var displaysChangedAt: TimeInterval?

    @objc private func workspaceChanged(_ note: Notification) {
        if note.name == NSWorkspace.activeSpaceDidChangeNotification { needsInventory = true }
        if note.name == NSWorkspace.didActivateApplicationNotification { focusMoved() }
        scheduleSync()
    }

    @objc private func tick() { requestSync() }

    /// Something else moved windows: read the desk again.
    func invalidate() {
        needsInventory = true
        sent = [:]
        scheduleSync()
    }

    func scheduleSync(after delay: DispatchTimeInterval = .milliseconds(80)) {
        guard isOn, probe == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.probe = nil
            self?.requestSync()
        }
        probe = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func requestSync() {
        guard isOn, !queued, !isPaused() else { return }
        queued = true
        inTurn { [weak self] in
            guard let self else { return }
            queued = false
            if sync() { scheduleSync(after: .milliseconds(160)) }
        }
    }

    /// True when a change was seen and needs one more look before acting on it.
    private func sync() -> Bool {
        guard isOn, !isPaused(), swipe == nil, NSEvent.pressedMouseButtons == 0 else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let displays = ScreenInfo.all()
        guard !displays.isEmpty,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let apps = RegularApps.all().filter { !$0.isHidden && (onlyBundle == nil || $0.bundleIdentifier == onlyBundle) }
        let eligible = Set(apps.map(\.processIdentifier))
        let parked = StageManager.parkedWindows(in: rows)
        var seen = Desk(displays: displays.map(\.visible), windows: [])
        var pids = Set<pid_t>()
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t, eligible.contains(pid),
                  let id = row[kCGWindowNumber as String] as? ID, !parked.contains(id) else { continue }
            seen.windows.insert(id)
            pids.insert(pid)
        }
        if seen != desk {
            if let desk, desk.displays.count != seen.displays.count { displaysChangedAt = now }
            desk = seen
            needsInventory = true
            return true
        }
        // Displays drop and return for a moment on wake: wait until they stay.
        if let changed = displaysChangedAt {
            guard now - changed > 1.2 else { scheduleSync(after: .milliseconds(400)); return false }
            displaysChangedAt = nil
        }
        guard needsInventory || retryAt.map({ now >= $0 }) == true else { return false }
        if !AX.isTrusted { AX.refreshTrust() }
        guard AX.isTrusted else { retryAt = now + 12; return false }
        needsInventory = false

        let found = engine.inventory(apps: apps.filter { pids.contains($0.processIdentifier) }, visibleIDs: seen.windows)
        retryAt = seen.windows.isSubset(of: Set(found.compactMap(\.windowID))) ? nil : now + 15
        let windows = found.filter { window in
            guard let id = window.windowID, engine.ledger.entries[id] == nil, !window.isMinimized, !window.app.isHidden else { return false }
            return floating[id] != window.app.processIdentifier && AX.canTile(window.element)
        }
        observer.update(apps: apps, windows: windows)
        place(windows, on: displays)
        return false
    }

    private func place(_ windows: [LiveWindow], on displays: [ScreenInfo]) {
        // A display that came back gets the windows it had, not the one that lent it room.
        let returned = Set(displays.map(\.uuid)).subtracting(screens.map(\.uuid))
        for uuid in returned { for id in strips[uuid]?.columns.flatMap(\.windows) ?? [] {
            for other in strips.keys where other != uuid { strips[other]?.remove(id) }
        } }
        screens = displays
        let previous = live
        live = Dictionary(windows.compactMap { w in w.windowID.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        for id in live.keys where previous[id] == nil { sent[id] = nil; current[id] = nil }

        // The way back goes to disk before anything moves.
        let existing = Self.existingWindows()
        homes.entries = homes.entries.filter { existing.contains($0.key) }
        let areas = displays.map(\.visible)
        for (id, window) in live where homes.entries[id]?.bundleID != window.bundleID {
            // An app opens where its last window was. With the strip already on, that can
            // be a column hanging past the edge, which is no place to go back to.
            let frame = previous.isEmpty ? window.frame : Geometry.keptOnScreen(window.frame, screens: areas, minimum: .infinity)
            homes.entries[id] = RestEntry(windowID: id, bundleID: window.bundleID, title: "", savedFrame: frame)
        }

        let focused = engine.focusedWindow()?.windowID
        for display in displays {
            var strip = strips[display.uuid] ?? ScrollStrip()
            let space = space(display)
            let mine = live.filter { id, window in
                if let owner = owner(of: id) { return owner == display.uuid }
                return Geometry.bestScreen(for: window.frame, among: displays.map(\.frame)).map { displays[$0].uuid == display.uuid } ?? false
            }
            let new = mine.filter { !strip.contains($0.key) }
            let wasEmpty = Set(strip.windows).isDisjoint(with: mine.keys)
            let known = strip.columns.flatMap(\.windows).filter { mine[$0] != nil }
            let widths = new.compactMapValues { self.known($0, on: display) }
            if wasEmpty, !new.isEmpty {
                strip.sync(present: known, existing: existing)
                // The first windows keep the order they stand in, at the nearest width.
                strip.adopt(new.map { ($0.key, $0.value.frame) }, in: space, tidy: true, shares: widths)
            } else {
                strip.sync(present: known + new.keys.sorted(), existing: existing, newShare: newShare(), shares: widths)
            }
            if let focused, strip.windows.contains(focused) { strip.setFocus(focused) }
            strip.reveal(in: space)
            strips[display.uuid] = strip
        }
        guard save() else { return }
        present(animated: true)
    }

    private func known(_ window: LiveWindow, on display: ScreenInfo) -> Double? {
        knownShare(window.bundleID, display.uuid, Self.full(display))
    }

    private static func full(_ display: ScreenInfo) -> CGFloat { display.visible.width - Tiler.gap }

    /// The focused window was given a width by hand: its app opens at it from now on.
    /// A stack's width belongs to all of it, not to one app.
    private func rememberShare(in strip: ScrollStrip, on display: ScreenInfo) {
        guard let id = strip.focus, let window = live[id], let c = strip.focusedColumn, strip.shown[c].windows == [id],
              strip.columns.contains(where: { $0.windows == [id] }) else { return }
        noteShare(window.bundleID, strip.shown[c].share, display.uuid, Self.full(display))
    }

    private func owner(of id: ID) -> String? {
        screens.first { strips[$0.uuid]?.contains(id) == true }?.uuid
    }

    /// Sides nothing may hang over, by display. Read again now and then: asking for the
    /// Stage Manager strip on every step of an animation would be slow.
    private var closedSides: [String: (left: Bool, right: Bool, at: TimeInterval)] = [:]

    private func closed(_ display: ScreenInfo) -> (left: Bool, right: Bool, at: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        if let known = closedSides[display.uuid], now - known.at < 1 || link != nil || swipe != nil { return known }
        let stage = StageManager.strip(on: display.frame)
        let area = display.visible
        let others = otherScreens(than: display.uuid)
        func blocked(_ x: CGFloat) -> Bool {
            others.contains { $0.intersects(CGRect(x: x, y: area.minY, width: 4000, height: area.height)) }
        }
        let sides = (left: stage?.side == .left || blocked(display.frame.minX - 4001), right: stage?.side == .right || blocked(display.frame.maxX + 1), at: now)
        closedSides[display.uuid] = sides
        return sides
    }

    private func space(_ display: ScreenInfo, adding guest: ID? = nil) -> ScrollStrip.Space {
        let sides = closed(display)
        var minimums: [ID: CGSize] = [:]
        for id in (strips[display.uuid]?.windows ?? []) + (guest.map { [$0] } ?? []) {
            let app = engine.minimumSize(for: live[id]?.bundleID ?? ""), own = learned[id] ?? .zero
            minimums[id] = CGSize(width: max(app.width, own.width), height: max(app.height, own.height))
        }
        return ScrollStrip.Space(area: display.visible, leftClosed: sides.left, rightClosed: sides.right, minimums: minimums)
    }

    /// Changes a display's strip. Its space is worked out first: reading the strips
    /// while one is being changed is a conflict Swift stops the app for.
    private func change(_ display: ScreenInfo, _ body: (inout ScrollStrip, ScrollStrip.Space) -> Void) {
        guard var strip = strips[display.uuid] else { return }
        body(&strip, space(display))
        strips[display.uuid] = strip
    }

    private func otherScreens(than uuid: String) -> [CGRect] { screens.filter { $0.uuid != uuid }.map(\.frame) }

    /// Windows were just laid out some other way (a saved space, a quick layout): the
    /// strip takes them over as they stand.
    func adopt(_ placements: [(LiveWindow, CGRect)]) {
        guard isOn else { return }
        let displays = ScreenInfo.all()
        screens = displays
        for (index, display) in displays.enumerated() {
            let here = placements.compactMap { window, frame -> (ID, CGRect)? in
                guard let id = window.windowID, Geometry.bestScreen(for: frame, among: displays.map(\.frame)) == index else { return nil }
                return (id, frame)
            }
            guard !here.isEmpty else { continue }
            for uuid in strips.keys where uuid != display.uuid { for (id, _) in here { strips[uuid]?.remove(id) } }
            var strip = strips[display.uuid] ?? ScrollStrip()
            strip.adopt(here, in: space(display), tidy: false)
            if let first = placements.first?.0.windowID, strip.contains(first) { strip.setFocus(first) }
            strips[display.uuid] = strip
        }
        invalidate()
    }

    // MARK: Commands

    var hasUndo: Bool { isOn && !history.isEmpty }

    /// The strip the keys act on: the focused window's, or the one under the pointer.
    private var activeDisplay: String? {
        if let id = engine.focusedWindow()?.windowID, let uuid = owner(of: id), strips[uuid]?.windows.contains(id) == true {
            if strips[uuid]?.focus != id { strips[uuid]?.setFocus(id) }
            return uuid
        }
        let here = engine.activeScreenUUID()
        return strips[here]?.isEmpty == false ? here : screens.first { strips[$0.uuid]?.isEmpty == false }?.uuid
    }

    /// Runs a command on the strip; false when there was nothing to do.
    @discardableResult
    func perform(_ command: StripCommand) -> Bool {
        guard isOn, swipe == nil else { return false }
        if command == .float { return toggleFloating() }
        guard let uuid = activeDisplay, let display = screens.first(where: { $0.uuid == uuid }), let old = strips[uuid] else { return false }
        if command == .nextDisplay { return sendToNextDisplay(from: uuid) }
        // Asking for a width is asking the app again how narrow it goes.
        switch command {
        case .cycleWidth, .cycleWidthBack, .fullWidth, .share: if let id = old.focus { learned[id] = nil }
        default: break
        }
        let space = space(display)
        var strip = old
        var done = true
        switch command {
        case .focusLeft: done = strip.focusColumn(by: -1)
        case .focusRight: done = strip.focusColumn(by: 1)
        case .focusUp: done = strip.focusWindow(by: -1)
        case .focusDown: done = strip.focusWindow(by: 1)
        case .focusFirst: done = strip.focusColumn(at: 0)
        case .focusLast: done = strip.focusColumn(at: strip.shown.count - 1)
        case .moveLeft: done = strip.moveColumn(by: -1)
        case .moveRight: done = strip.moveColumn(by: 1)
        case .cycleWidth: strip.cycleShare()
        case .cycleWidthBack: strip.cycleShare(by: -1)
        case .fullWidth: strip.toggleFull()
        case .stack: done = strip.stack()
        case .unstack: done = strip.unstack()
        case .tabs: done = strip.toggleTabs()
        case .center: strip.center(in: space)
        case .column(let n): done = strip.focusColumn(at: n - 1)
        case .share(let share): strip.setShare(share)
        case .layout(let pattern): strip.apply(pattern, in: space)
        case .float, .nextDisplay: break
        }
        guard done else { NSSound.beep(); return false }
        if command != .center { strip.reveal(in: space) }
        if strip.shape != old.shape {
            history.append((uuid, old))
            if history.count > 20 { history.removeFirst() }
        }
        strips[uuid] = strip
        switch command {
        case .cycleWidth, .cycleWidthBack, .share: rememberShare(in: strip, on: display)
        default: break
        }
        if let id = strip.focus, id != old.focus || engine.focusedWindow()?.windowID != id { focus(id) }
        present(animated: true)
        showPill(on: display)
        save()
        return true
    }

    /// Puts the strip back as it was before the last change of order or width.
    func undo() {
        guard isOn, let last = history.popLast(), let display = screens.first(where: { $0.uuid == last.display }),
              let now = strips[last.display] else { return }
        var strip = last.strip
        let open = now.windows
        // Windows that came later aren't in that picture: they keep the width they have.
        let widths = Dictionary(now.columns.flatMap { column in column.windows.map { ($0, column.share) } }, uniquingKeysWith: { a, _ in a })
        strip.sync(present: open, existing: Set(now.columns.flatMap(\.windows)), shares: widths)
        // The width being undone is no longer the one its app opens at.
        for column in strip.columns where column.windows.count == 1 {
            guard let window = live[column.windows[0]], let undone = widths[column.windows[0]], abs(undone - column.share) > 0.001,
                  let known = known(window, on: display), abs(known - undone) < 0.001 else { continue }
            noteShare(window.bundleID, column.share, display.uuid, Self.full(display))
        }
        strip.reveal(in: space(display))
        strips[last.display] = strip
        present(animated: true)
        showPill(on: display)
        save()
    }

    /// How many windows are on the strip in use.
    var focusedDisplayCount: Int { activeDisplay.flatMap { strips[$0]?.windows.count } ?? 0 }

    /// Whether the focused window is on the strip, for the menu.
    var focusedState: (isFloating: Bool, column: ScrollStrip.Column?)? {
        guard isOn, let window = engine.focusedWindow(), let id = window.windowID else { return nil }
        var column: ScrollStrip.Column?
        if let strip = owner(of: id).flatMap({ strips[$0] }), let i = strip.shown.firstIndex(where: { $0.windows.contains(id) }) {
            column = strip.shown[i]
            column?.share = strip.filledShares[i]
        }
        return (floating[id] == window.app.processIdentifier, column)
    }

    private func toggleFloating() -> Bool {
        guard let window = engine.focusedWindow(), let id = window.windowID else { NSSound.beep(); return false }
        if floating[id] == window.app.processIdentifier {
            floating[id] = nil
            let here = Geometry.bestScreen(for: window.frame, among: screens.map(\.frame)).map { screens[$0] } ?? screens.first
            guard let display = here else { return false }
            homes.entries[id] = RestEntry(windowID: id, bundleID: window.bundleID, title: "", savedFrame: window.frame)
            live[id] = window
            strips[display.uuid, default: ScrollStrip()].add(id, share: known(window, on: display) ?? newShare())
            change(display) { $0.reveal(in: $1) }
            guard save() else { return false }
            present(animated: true)
            return true
        }
        guard let uuid = owner(of: id), let display = screens.first(where: { $0.uuid == uuid }) else { NSSound.beep(); return false }
        floating[id] = window.app.processIdentifier
        settleNow()
        strips[uuid]?.remove(id)
        change(display) { $0.reveal(in: $1) }
        let area = display.visible
        // Back to its own frame when that is on this display and leaves the strip in view,
        // else a card in the middle.
        var frame = homes.entries[id]?.savedFrame ?? .zero
        if !area.contains(frame) || frame.width > area.width * 0.8 {
            let size = CGSize(width: min(window.frame.width, area.width * 0.6), height: area.height * 0.75)
            frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        }
        homes.entries[id] = nil
        live[id] = nil
        current[id] = nil; sent[id] = nil
        engine.move(window, to: frame)
        AX.raise(window.element)
        present(animated: true)
        save()
        return true
    }

    private func sendToNextDisplay(from uuid: String) -> Bool {
        let order = screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        guard order.count > 1, let i = order.firstIndex(where: { $0.uuid == uuid }), let id = strips[uuid]?.focus else { NSSound.beep(); return false }
        let target = order[(i + 1) % order.count]
        transfer(id, to: target)
        focus(id)
        showPill(on: target)
        return true
    }

    /// The width a window takes when it moves to another display.
    private func share(of id: ID, on target: ScreenInfo) -> Double {
        live[id].flatMap { known($0, on: target) } ?? owner(of: id).flatMap { strips[$0]?.columns.first { $0.windows.contains(id) }?.share } ?? newShare()
    }

    private func transfer(_ id: ID, to target: ScreenInfo, drop: ScrollStrip.Drop? = nil) {
        guard let from = owner(of: id), from != target.uuid, let source = screens.first(where: { $0.uuid == from }) else { return }
        let share = share(of: id, on: target)
        let space = space(target, adding: id)
        strips[from]?.remove(id)
        change(source) { $0.reveal(in: $1) }
        if let drop { strips[target.uuid, default: ScrollStrip()].place(id, drop, share: share, in: space) }
        else { strips[target.uuid, default: ScrollStrip()].add(id, share: share) }
        change(target) { $0.reveal(in: $1) }
        learned[id] = nil
        present(animated: true)
        save()
    }

    // MARK: Focus

    private var focusedByUs: TimeInterval = 0
    private var focusWaiting = false

    private func focus(_ id: ID) {
        guard let window = live[id] else { return }
        focusedByUs = ProcessInfo.processInfo.systemUptime
        AX.setBool(window.element, kAXMainAttribute, true)
        AX.raise(window.element)
        AX.setBool(AX.app(window.app.processIdentifier), kAXFrontmostAttribute, true)
        window.app.activate()
    }

    /// Another window took focus (a click, ⌘Tab, the Dock): bring its column into view.
    private func focusMoved() {
        guard isOn, swipe == nil, !isPaused() else { return }
        // Late echoes of our own focus changes would pull the strip back.
        guard ProcessInfo.processInfo.systemUptime - focusedByUs > 0.4 else { return }
        // Never move a window under a pressed mouse button.
        guard NSEvent.pressedMouseButtons == 0 else { focusWaiting = true; return }
        guard let id = engine.focusedWindow()?.windowID, let uuid = owner(of: id), var strip = strips[uuid],
              strip.windows.contains(id), let display = screens.first(where: { $0.uuid == uuid }) else { return }
        let before = strip
        strip.setFocus(id)
        strip.reveal(in: space(display))
        guard strip != before else { return }
        strips[uuid] = strip
        if strip.offset != before.offset || !strip.tabBars(in: space(display)).isEmpty { present(animated: true) }
    }

    // MARK: Motion

    /// Where each window is on its strip right now, edges of the display ignored.
    private var current: [ID: CGRect] = [:]
    private var from: [ID: CGRect] = [:]
    private var goal: [ID: CGRect] = [:]
    /// The position and size last asked of each window.
    private var sent: [ID: CGRect] = [:]
    private var startedAt: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var riding: Set<pid_t> = []
    private static let duration: CFTimeInterval = 0.26

    private func targets() -> [ID: CGRect] {
        var all: [ID: CGRect] = [:]
        for display in screens {
            guard let strip = strips[display.uuid] else { continue }
            all.merge(strip.frames(in: space(display)).filter { live[$0.key] != nil }) { a, _ in a }
        }
        return all
    }

    private func present(animated: Bool) {
        goal = targets()
        for id in goal.keys where current[id] == nil { current[id] = live[id]?.frame }
        current = current.filter { goal[$0.key] != nil }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { beginRide(); finishMotion(); return }
        guard goal.contains(where: { id, frame in current[id] != frame || sent[id]?.size != frame.size }) else {
            drawTabs()
            return
        }
        from = current
        startedAt = CACurrentMediaTime()
        beginRide()
        if link == nil {
            link = NSScreen.main?.displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
    }

    private func beginRide() {
        keeps = StageManager.isOn ? Self.stageManagerKeeps : 1
        let pids = Set(goal.keys.compactMap { live[$0]?.app.processIdentifier }).subtracting(riding)
        guard !pids.isEmpty else { return }
        riding.formUnion(pids)
        mover.begin(pids)
    }

    @objc private func step() {
        let progress = min(1, (CACurrentMediaTime() - startedAt) / Self.duration)
        guard progress < 1 else { finishMotion(); return }
        let eased = 1 - pow(1 - progress, 4)
        for (id, target) in goal {
            let start = from[id] ?? target
            current[id] = CGRect(x: start.minX + (target.minX - start.minX) * eased,
                                 y: start.minY + (target.minY - start.minY) * eased,
                                 width: target.width, height: target.height)
        }
        show(settle: false)
    }

    private func finishMotion() {
        link?.invalidate()
        link = nil
        for (id, target) in goal { current[id] = target }
        show(settle: true)
        endRide()
    }

    private func endRide() {
        guard !riding.isEmpty else { return }
        mover.end(keepOff: Set(live.values.filter { engine.isChromium($0.bundleID) }.map(\.app.processIdentifier)))
        riding = []
    }

    /// Finishes any motion and lets every pending move through, before other code
    /// takes the windows.
    func settleNow() {
        guard link != nil || swipe != nil else { return }
        swipe = nil
        finishMotion()
        mover.stop()
    }

    /// How much of a window Stage Manager insists on keeping in view, measured on macOS
    /// 27. It pulls back anything further out a moment after it stops.
    private static let stageManagerKeeps: CGFloat = 350
    private var keeps: CGFloat = 1
    private var away: Set<ID> = []

    private func show(settle: Bool) {
        for display in screens {
            guard let strip = strips[display.uuid] else { continue }
            let space = space(display), others = otherScreens(than: display.uuid)
            for id in strip.windows {
                guard let frame = current[id], let window = live[id] else { continue }
                let origin = ScrollStrip.resting(frame, area: display.visible, space: space, otherScreens: others,
                                                 keeps: keeps, moving: !settle)
                // An app may shrink a window while it is away: ask for its size again.
                if origin.y != frame.minY { away.insert(id) } else if away.remove(id) != nil { sent[id] = nil }
                let wanted = CGRect(origin: origin, size: frame.size)
                let handle = WindowMover.Window(id: id, pid: window.app.processIdentifier, element: window.element)
                guard settle else {
                    guard sent[id] != wanted else { continue }
                    mover.move(handle, to: origin, size: sent[id]?.size == wanted.size ? nil : wanted.size)
                    sent[id] = wanted
                    moved.insert(id)
                    continue
                }
                guard sent[id] != wanted || moved.contains(id) || doubted.contains(id) else { continue }
                sent[id] = wanted
                let inView = origin == frame.origin
                mover.move(handle, to: origin, size: wanted.size) { [weak self] actual in
                    Task { @MainActor in self?.arrived(id, wanted: wanted, actual: actual, inView: inView) }
                }
            }
        }
        if settle { moved = [] }
        drawTabs()
    }

    /// Windows sent somewhere since the last time they settled.
    private var moved: Set<ID> = []

    /// An app that refuses its column's width gets a column as wide as it insists on. One
    /// look isn't enough: leaving full screen, a zoom or the tiling of macOS itself hold a
    /// size for a moment, and taking that for the smallest would leave the column stuck.
    private func arrived(_ id: ID, wanted: CGRect, actual: CGRect?, inView: Bool, again: Bool = false) {
        guard isOn, link == nil, swipe == nil, inView, sent[id] == wanted, let actual else { return }
        doubted.remove(id)
        var minimum = learned[id] ?? .zero
        if actual.width > wanted.width + 6 { minimum.width = max(minimum.width, actual.width) }
        if actual.height > wanted.height + 6 { minimum.height = max(minimum.height, actual.height) }
        guard minimum != (learned[id] ?? .zero), let uuid = owner(of: id),
              let display = screens.first(where: { $0.uuid == uuid }) else { return }
        guard again else {
            doubted.insert(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in self?.askAgain(id, wanted: wanted) }
            return
        }
        learned[id] = minimum
        Log.file("Strip: \(live[id]?.app.localizedName ?? "") won't go below \(Int(minimum.width))×\(Int(minimum.height)) (asked \(Int(wanted.width))×\(Int(wanted.height)))")
        change(display) { $0.reveal(in: $1) }
        present(animated: true)
        checkLater(id, asked: wanted.size, tries: 4)
    }

    /// Some hold a size for longer than both looks. A window that really can't be smaller
    /// doesn't change when asked once more; one that now can gets its column back.
    private func checkLater(_ id: ID, asked: CGSize, tries: Int) {
        guard tries > 0, let minimum = learned[id] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1500)) { [weak self] in
            guard let self, self.isOn, self.learned[id] == minimum, let window = self.live[id] else { return }
            guard self.link == nil, self.swipe == nil, NSEvent.pressedMouseButtons == 0, !self.away.contains(id), let place = self.sent[id],
                  (AX.attribute(window.element, "AXFullScreen") as Bool?) != true else { self.checkLater(id, asked: asked, tries: tries - 1); return }
            let handle = WindowMover.Window(id: id, pid: window.app.processIdentifier, element: window.element)
            self.mover.move(handle, to: place.origin, size: asked) { [weak self] actual in
                Task { @MainActor in
                    guard let self, self.isOn, self.learned[id] == minimum, let actual,
                          actual.width < minimum.width - 6 || actual.height < minimum.height - 6,
                          let uuid = self.owner(of: id), let display = self.screens.first(where: { $0.uuid == uuid }) else { return }
                    self.learned[id] = nil
                    self.sent[id] = nil
                    self.change(display) { $0.reveal(in: $1) }
                    self.present(animated: true)
                }
            }
        }
    }

    private func askAgain(_ id: ID, wanted: CGRect) {
        // Moved since: it stays in doubt until it settles.
        guard isOn, link == nil, swipe == nil, sent[id] == wanted, NSEvent.pressedMouseButtons == 0, let window = live[id],
              (AX.attribute(window.element, "AXFullScreen") as Bool?) != true else { return }
        let handle = WindowMover.Window(id: id, pid: window.app.processIdentifier, element: window.element)
        mover.move(handle, to: wanted.origin, size: wanted.size) { [weak self] actual in
            Task { @MainActor in self?.arrived(id, wanted: wanted, actual: actual, inView: true, again: true) }
        }
    }

    // MARK: Swiping

    private var swipe: (display: String, wanted: CGFloat)?
    private var lastStep: TimeInterval = 0

    private func display(at point: CGPoint) -> ScreenInfo? { screens.first { $0.frame.contains(point) } }

    /// Tells the gestures where there is a strip to move. They can't ask: they decide on
    /// their own thread, without waiting for this one.
    func updateGestureAreas() {
        gestures.areas = isOn && !isPaused() ? screens.filter { strips[$0.uuid]?.isEmpty == false }.map(\.frame) : []
    }

    private func swipeBegan(at point: CGPoint) {
        guard isOn, !isPaused(), let display = display(at: point), let strip = strips[display.uuid], !strip.isEmpty else { return }
        // Take over a strip that is still gliding from where it is.
        let space = space(display)
        if link != nil, let id = strip.windows.first, let now = current[id], let rest = strip.frames(in: space)[id] {
            strips[display.uuid]?.offset = strip.offset + rest.minX - now.minX
        }
        link?.invalidate()
        link = nil
        goal = targets()
        swipe = (display.uuid, strips[display.uuid]?.offset ?? 0)
        beginRide()
    }

    private func swiped(_ delta: CGFloat) {
        guard var now = swipe, let display = screens.first(where: { $0.uuid == now.display }) else { return }
        let space = space(display)
        guard var strip = strips[now.display] else { return }
        now.wanted = strip.withinReach(now.wanted - delta, in: space)
        swipe = now
        strip.offset = strip.dragged(to: now.wanted, in: space)
        strips[now.display] = strip
        for (id, frame) in strip.frames(in: space) where live[id] != nil { current[id] = frame }
        show(settle: false)
        showPill(on: display)
    }

    private func swipeEnded(_ velocity: CGFloat, lean: CGFloat) {
        guard let now = swipe, let display = screens.first(where: { $0.uuid == now.display }) else { return }
        swipe = nil
        let before = strips[now.display]?.focus
        change(display) { $0.land(velocity: -velocity, lean: -lean, in: $1) }
        if let id = strips[now.display]?.focus, id != before { focus(id) }
        present(animated: true)
        showPill(on: display)
    }

    /// ⌥ and a mouse wheel: one column per notch.
    private func wheel(_ step: Int, at point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        guard isOn, !isPaused(), now - lastStep > 0.12, let display = display(at: point), var strip = strips[display.uuid] else { return }
        lastStep = now
        guard strip.focusColumn(by: step) else { return }
        strip.reveal(in: space(display))
        strips[display.uuid] = strip
        if let id = strip.focus { focus(id) }
        present(animated: true)
        showPill(on: display)
    }

    // MARK: Dragging windows

    private var drag: (id: ID, frame: CGRect)?
    private var previewWork: DispatchWorkItem?
    /// A place was shown since the button went down.
    private var hasPreview = false

    private func watchMouse() {
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let point = event.cgEvent?.location
            MainActor.assumeIsolated { self?.pressed(at: point) }
        }
        let moved = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            let point = event.cgEvent?.location
            MainActor.assumeIsolated { self?.dragged(to: point) }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            let point = event.cgEvent?.location
            MainActor.assumeIsolated { self?.released(at: point) }
        }
        monitors = [down, moved, up].compactMap { $0 }
    }

    private func pressed(at point: CGPoint?) {
        drag = nil
        hasPreview = false
        guard let point, link == nil,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0, let box = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box), frame.insetBy(dx: -4, dy: -4).contains(point) else { continue }
            if let id = row[kCGWindowNumber as String] as? ID, live[id] != nil, owner(of: id) != nil { drag = (id, frame) }
            return
        }
    }

    private static func frame(of id: ID) -> CGRect? {
        guard let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              let box = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: box)
    }

    private func hasMoved(_ frame: CGRect, from start: CGRect) -> Bool {
        abs(frame.minX - start.minX) > 5 || abs(frame.minY - start.minY) > 5
    }

    private func hasResized(_ frame: CGRect, from start: CGRect) -> Bool {
        abs(frame.width - start.width) > 3 || abs(frame.height - start.height) > 3
    }

    private func dragged(to point: CGPoint?) {
        guard let point, drag != nil, previewWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            previewWork = nil
            previewDrop(at: point)
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24), execute: work)
    }

    /// Shows the place a dragged window would take, wherever the pointer is.
    private func previewDrop(at point: CGPoint) {
        guard let drag, let landing = landing(of: drag, at: point) else { dragPreview.hide(); return }
        let space = space(landing.display, adding: drag.id)
        var strip = strips[landing.display.uuid] ?? ScrollStrip()
        strip.place(drag.id, landing.drop, share: share(of: drag.id, on: landing.display), in: space)
        guard let target = strip.frames(in: space)[drag.id]?.intersection(landing.display.visible), !target.isNull, target.width > 40 else { dragPreview.hide(); return }
        hasPreview = true
        dragPreview.show([TilingDragPreview.Tile(id: drag.id, frame: target, appName: live[drag.id]?.app.localizedName ?? "", dragged: true)])
    }

    /// Where a dragged window goes if it's let go now; nothing while it's being resized.
    private func landing(of drag: (id: ID, frame: CGRect), at point: CGPoint) -> (display: ScreenInfo, drop: ScrollStrip.Drop)? {
        // macOS may resize a window it tiles at an edge or drops on a smaller display:
        // once a place was shown, this is a move.
        guard let frame = Self.frame(of: drag.id), hasMoved(frame, from: drag.frame), hasPreview || !hasResized(frame, from: drag.frame),
              let display = display(at: point) else { return nil }
        let strip = strips[display.uuid] ?? ScrollStrip()
        return (display, strip.drop(drag.id, at: point, moved: frame.minX - drag.frame.minX, in: space(display, adding: drag.id)))
    }

    private func released(at point: CGPoint?) {
        previewWork?.cancel()
        previewWork = nil
        dragPreview.hide()
        let start = drag
        let landing = start.flatMap { start in point.flatMap { self.landing(of: start, at: $0) } }
        drag = nil
        let waiting = focusWaiting
        focusWaiting = false
        guard start != nil || waiting else { return }
        // Give the app a moment to report where the window ended up.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60)) { [weak self] in
            self?.inTurn { [weak self] in
                // `self.` spelled out: Swift 6.0 and 6.1 ask for it in here.
                guard let self, self.isOn else { return }
                if let start { self.drop(start.id, from: start.frame, landing: landing) }
                if waiting { self.focusMoved() }
                self.scheduleSync()
            }
        }
    }

    #if DEBUG
    /// For development builds: drags a window by its title bar without taking the pointer.
    /// The place it would take stays on screen for a moment.
    func testDrag(_ id: ID, to point: CGPoint, resizedTo size: CGSize? = nil) {
        guard let window = live[id], let frame = Self.frame(of: id) else { return }
        let hold = CGPoint(x: 100, y: 12)
        pressed(at: CGPoint(x: frame.minX + hold.x, y: frame.minY + hold.y))
        func step(_ after: Double, _ to: CGPoint) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { AX.setPosition(window.element, CGPoint(x: to.x - hold.x, y: to.y - hold.y)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + after + 0.15) { [weak self] in self?.dragged(to: to) }
        }
        step(0, CGPoint(x: frame.minX + hold.x, y: frame.minY + hold.y + 30))
        step(0.25, point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            Log.file("Strip test drag: from \(frame) to \(Self.frame(of: id) ?? .null)")
            // What macOS does to a window let go at an edge.
            if let size { AX.setSize(window.element, size) }
            self?.released(at: point)
        }
    }
    #endif

    private func drop(_ id: ID, from start: CGRect, landing: (display: ScreenInfo, drop: ScrollStrip.Drop)?) {
        guard let window = live[id], let now = AX.frame(window.element), let uuid = owner(of: id),
              let home = screens.first(where: { $0.uuid == uuid }), var strip = strips[uuid],
              // Going full screen isn't a width.
              (AX.attribute(window.element, "AXFullScreen") as Bool?) != true else { return }
        let old = strip
        let space = space(home)
        // What was shown comes first: macOS resizes a window dropped on a smaller display
        // or at an edge, and that is a move, not a new width.
        if let landing, landing.display.uuid != uuid {
            current[id] = now
            sent[id] = nil
            transfer(id, to: landing.display, drop: landing.drop)
            return
        }
        if let landing {
            strip.place(id, landing.drop, in: space)
        } else if hasResized(now, from: start) {
            strip.setFocus(id)
            if abs(now.width - start.width) > 3 {
                learned[id] = nil
                strip.setShare(Double((now.width + space.gap) / (space.view.width + space.gap)))
                rememberShare(in: strip, on: home)
            }
        } else if !hasMoved(now, from: start) {
            return
        }
        strip.reveal(in: space)
        if strip.shape != old.shape { history.append((uuid, old)) }
        strips[uuid] = strip
        current[id] = now
        sent[id] = nil
        present(animated: true)
        save()
    }

    // MARK: Tab bars and the pill

    private var titles: [ID: String] = [:]
    private var icons: [String: NSImage] = [:]

    private func icon(_ window: LiveWindow) -> NSImage? {
        if icons[window.bundleID] == nil { icons[window.bundleID] = window.app.icon }
        return icons[window.bundleID]
    }

    private func drawTabs() {
        var bars: [StripTabs.Bar] = []
        for display in screens {
            guard let strip = strips[display.uuid] else { continue }
            let space = space(display)
            for bar in strip.tabBars(in: space) {
                guard let window = current[bar.active] else { continue }
                // Follow the windows while they glide.
                let frame = CGRect(x: window.minX, y: window.minY - space.tabHeight, width: bar.frame.width, height: bar.frame.height)
                let cut = (space.leftClosed && frame.minX < display.visible.minX - 1) || (space.rightClosed && frame.maxX > display.visible.maxX + 1)
                guard !cut, frame.intersects(display.visible) else { continue }
                bars.append(StripTabs.Bar(frame: frame, tabs: bar.windows.compactMap { id in
                    live[id].map { window in
                        if titles[id] == nil || (link == nil && swipe == nil) { titles[id] = AX.attribute(window.element, kAXTitleAttribute) ?? "" }
                        let title = titles[id] ?? ""
                        return StripTabs.Tab(id: id, title: title.isEmpty ? window.app.localizedName ?? "" : title,
                                             icon: icon(window), isActive: id == bar.active)
                    }
                }))
            }
        }
        tabs.show(bars) { [weak self] id in
            guard let self, let uuid = owner(of: id) else { return }
            strips[uuid]?.setFocus(id)
            focus(id)
            drawTabs()
        }
    }

    private func showPill(on display: ScreenInfo) {
        guard let strip = strips[display.uuid], strip.shown.count > 1 else { return }
        let inView = Set(strip.columnsInView(in: space(display)))
        pill.show(strip.shown.enumerated().map { index, column in
            let shown = column.windows.prefix(3).filter { live[$0] != nil }
            return StripPill.Item(windows: shown, icons: shown.compactMap { live[$0].flatMap(icon) },
                           isFocused: index == strip.focusedColumn, isInView: inView.contains(index))
        }, on: display.visible, titleOf: { [weak self] in self?.title(of: $0) ?? "" },
           onMove: { [weak self] in self?.move($0, to: $1) }) { [weak self] in self?.go(to: $0) }
    }

    /// An icon dragged to another place in the pill: its column goes there on the strip.
    private func move(_ id: ID, to place: Int) {
        guard isOn, swipe == nil, !isPaused(), let uuid = owner(of: id), let old = strips[uuid],
              let display = screens.first(where: { $0.uuid == uuid }) else { return }
        var strip = old
        if strip.moveColumn(of: id, to: place) {
            strip.reveal(in: space(display))
            history.append((uuid, old))
            if history.count > 20 { history.removeFirst() }
            strips[uuid] = strip
            present(animated: true)
            save()
        }
        showPill(on: display)
    }

    private func title(of id: ID) -> String {
        guard let window = live[id] else { return "" }
        // The pointer is waiting: an app that doesn't answer gets its name instead.
        AXUIElementSetMessagingTimeout(window.element, 0.25)
        defer { AXUIElementSetMessagingTimeout(window.element, 0) }
        let title: String = AX.attribute(window.element, kAXTitleAttribute) ?? ""
        return title.isEmpty ? window.app.localizedName ?? "" : title
    }

    /// A click on the pill, or a window picked in the palette: scroll until it is in view,
    /// and use it. False when it isn't on the strip now.
    @discardableResult
    func go(to id: ID) -> Bool {
        guard isOn, swipe == nil, !isPaused(), live[id] != nil, let uuid = owner(of: id), strips[uuid]?.windows.contains(id) == true,
              let display = screens.first(where: { $0.uuid == uuid }) else { return false }
        strips[uuid]?.setFocus(id)
        change(display) { $0.reveal(in: $1) }
        focus(id)
        present(animated: true)
        showPill(on: display)
        return true
    }

    /// One line per window for the log, to check a build against.
    func describe() -> String {
        screens.map { display in
            guard let strip = strips[display.uuid] else { return "–" }
            let columns = strip.shown.map { column in
                "\(column.windows.map { "\($0)\($0 == strip.focus ? "*" : "")" }.joined(separator: column.tabbed ? "|" : "/")):\(String(format: "%.2f", column.share))"
            }
            return "[\(Int(display.visible.width))×\(Int(display.visible.height)) @\(Int(strip.offset))] " + columns.joined(separator: "  ")
        }.joined(separator: "  ·  ")
    }
}
