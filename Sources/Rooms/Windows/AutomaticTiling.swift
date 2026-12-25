import AppKit
import RoomsCore

/// Watch the current Space cheaply through the window server. Only enumerate
/// accessibility elements when the set of on-screen windows or displays changes.
@MainActor
final class AutomaticTiling {
    private struct Desktop: Equatable {
        var displays: [CGRect]
        var windows: [CGWindowID: Int]
    }

    private var previous: Desktop?
    private let windowObserver = TilingWindowObserver()
    private var needsInventory = true
    private var retryAt: TimeInterval?
    private var members: [String: [CGWindowID]] = [:]
    private var areas: [String: CGRect] = [:]

    private struct ManualLayout {
        let screen: String
        let area: CGRect
        let frames: [CGWindowID: CGRect]
    }
    private var manualLayouts: [ManualLayout] = []

    func rememberManualLayout(_ placement: [(LiveWindow, CGRect)], on screen: ScreenInfo) {
        updateSlots(placement)
        let frames = Dictionary(placement.compactMap { window, frame in
            window.windowID.map { ($0, frame) }
        }, uniquingKeysWith: { first, _ in first })
        guard frames.count == placement.count, !frames.isEmpty else { return }
        saveLayout(frames, on: screen.uuid, area: screen.visible)
    }

    private func saveLayout(_ frames: [CGWindowID: CGRect], on screen: String, area: CGRect) {
        manualLayouts.removeAll { $0.screen == screen && $0.frames.keys == frames.keys }
        manualLayouts.append(ManualLayout(screen: screen, area: area, frames: frames))
        if manualLayouts.count > 32 { manualLayouts.removeFirst() }
    }

    private var slots: [CGWindowID: CGRect] = [:]
    private var live: [CGWindowID: LiveWindow] = [:]
    private struct Drag {
        let id: CGWindowID
        let frame: CGRect
        let serverFrame: CGRect
        let screen: String
    }

    private struct Drop {
        let ids: [CGWindowID]
        let frames: [CGRect]
    }

    private let dragPreview = TilingDragPreview()
    private var drag: Drag?
    private var dragPoint: CGPoint?
    private var previewWork: DispatchWorkItem?
    private var monitors: [Any] = []

    func watchChanges(_ onChange: @escaping () -> Void) {
        windowObserver.onChange = onChange
    }

    private var floating: [CGWindowID: pid_t] = [:]

    func isFloating(_ window: LiveWindow) -> Bool {
        guard let id = window.windowID else { return false }
        return floating[id] == window.app.processIdentifier
    }

    func toggleFloating(_ window: LiveWindow) {
        guard let id = window.windowID, !window.app.isTerminated else { return }
        floating[id] = isFloating(window) ? nil : window.app.processIdentifier
        invalidateInventory()
    }

    func invalidateInventory() {
        needsInventory = true
    }

    func watchGestures(engine: WindowEngine, finish: @escaping @MainActor (CGWindowID, CGRect, CGPoint) -> Void) {
        if let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            guard let self else { return }
            cancelDrag()
            guard let point = event.cgEvent?.location,
                  slots.values.contains(where: { $0.insetBy(dx: -9, dy: -9).contains(point) }),
                  let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
            for row in rows {
                guard row[kCGWindowLayer as String] as? Int == 0,
                      let box = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: box),
                      rect.insetBy(dx: -3, dy: -3).contains(point) else { continue }
                if let id = row[kCGWindowNumber as String] as? CGWindowID,
                   let window = live[id], let frame = AX.frame(window.element),
                   let screen = members.first(where: { $0.value.contains(id) })?.key,
                   isAtSlot(id, frame: frame) {
                    drag = Drag(id: id, frame: frame, serverFrame: rect, screen: screen)
                }
                break
            }
        }) { monitors.append(down) }
        if let movement = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self, weak engine] event in
            guard let self, let engine else { return }
            trackDrag(event, engine: engine)
        }) { monitors.append(movement) }
        if let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] event in
            guard let self, let start = drag else { return }
            cancelDrag()
            if let point = event.cgEvent?.location { finish(start.id, start.frame, point) }
        }) { monitors.append(up) }
    }

    func finishGesture(_ id: CGWindowID, from start: CGRect, at point: CGPoint, engine: WindowEngine) {
        guard let screen = members.first(where: { $0.value.contains(id) })?.key,
              let area = areas[screen], let window = live[id],
              let current = AX.frame(window.element), let slot = slots[id], isAtSlot(id, frame: start),
              let order = members[screen] else { return }
        guard area.contains(point) else { return }

        let resized = abs(current.width-start.width) > 3 || abs(current.height-start.height) > 3
        if resized {
            var layout = order.compactMap { slots[$0] }
            guard layout.count == order.count else { return }
            for horizontal in [true, false] {
                let low: KeyPath<CGRect, CGFloat> = horizontal ? \.minX : \.minY
                let high: KeyPath<CGRect, CGFloat> = horizontal ? \.maxX : \.maxY
                for leading in [true, false] {
                    let edge = leading ? low : high
                    let delta = current[keyPath: edge] - start[keyPath: edge]
                    guard abs(delta) > 3 else { continue }
                    let line = slot[keyPath: edge]
                    let opposite = line + (leading ? -Tiler.gap : Tiler.gap)
                    let same = layout.indices.filter {
                        abs(layout[$0][keyPath: edge]-line) < 2 &&
                            (!horizontal || (layout[$0].minY < slot.maxY && layout[$0].maxY > slot.minY) || slot.height >= area.height - 2*Tiler.gap)
                    }
                    let adjacent = layout.indices.filter { index in
                        abs(layout[index][keyPath: leading ? high : low]-opposite) < 2 &&
                            (!horizontal || same.contains { layout[$0].minY < layout[index].maxY && layout[$0].maxY > layout[index].minY })
                    }
                    let connected = layout.indices.filter { index in
                        abs(layout[index][keyPath: edge]-line) < 2 &&
                            (!horizontal || adjacent.contains { layout[$0].minY < layout[index].maxY && layout[$0].maxY > layout[index].minY })
                    }
                    guard !adjacent.isEmpty else { continue }
                    let left = leading ? adjacent : connected, right = leading ? connected : adjacent
                    func spare(_ i: Int) -> CGFloat {
                        let minimum = engine.minimumSize(for: live[order[i]]?.bundleID ?? "")
                        return max(0, horizontal ? layout[i].width - max(160, minimum.width) : layout[i].height - max(100, minimum.height))
                    }
                    let shift = max(-(left.map(spare).min() ?? 0), min(delta, right.map(spare).min() ?? 0))
                    for i in left {
                        if horizontal { layout[i].size.width += shift } else { layout[i].size.height += shift }
                    }
                    for i in right {
                        if horizontal { layout[i].origin.x += shift; layout[i].size.width -= shift }
                        else { layout[i].origin.y += shift; layout[i].size.height -= shift }
                    }
                }
            }
            if layout != order.compactMap({ slots[$0] }) {
                engine.recordTilingUndo(order.compactMap { key in
                    guard let window = live[key], let frame = slots[key] else { return nil }
                    return (window, frame)
                }, on: screen, order: order)
                saveLayout(Dictionary(zip(order, layout), uniquingKeysWith: { first, _ in first }), on: screen, area: area)
            }
            for (key, rect) in zip(order, layout) where slots[key] != rect || key == id {
                slots[key] = rect
                if let w = live[key] { engine.move(w, to: rect) }
            }
        } else if moved(current, from: start) {
            if let drop = proposedDrop(id, on: screen, at: point, engine: engine) {
                let original = order.compactMap { key -> (LiveWindow, CGRect)? in
                    guard let originalWindow = live[key], let originalFrame = slots[key] else { return nil }
                    return (originalWindow, key == id ? start : AX.frame(originalWindow.element) ?? originalFrame)
                }
                engine.recordTilingUndo(original, on: screen, order: order)
                saveLayout(Dictionary(zip(drop.ids, drop.frames), uniquingKeysWith: { first, _ in first }), on: screen, area: area)
                members[screen] = drop.ids
                for (key, frame) in zip(drop.ids, drop.frames) where slots[key] != frame || key == id {
                    slots[key] = frame
                    if let w = live[key] { engine.move(w, to: frame) }
                }
            } else {
                engine.move(window, to: slot)
            }
        }
    }

    private func isAtSlot(_ id: CGWindowID, frame: CGRect) -> Bool {
        guard let slot = slots[id] else { return false }
        return abs(slot.minX - frame.minX) < 6 && abs(slot.minY - frame.minY) < 6
    }

    private func moved(_ frame: CGRect, from start: CGRect) -> Bool {
        abs(frame.minX - start.minX) > 5 || abs(frame.minY - start.minY) > 5
    }

    private func trackDrag(_ event: NSEvent, engine: WindowEngine) {
        guard drag != nil, let point = event.cgEvent?.location else { return }
        dragPoint = point
        guard previewWork == nil else { return }
        let work = DispatchWorkItem { [weak self, weak engine] in
            guard let self else { return }
            self.previewWork = nil
            guard let engine, let point = self.dragPoint else { return }
            self.updateDragPreview(at: point, engine: engine)
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(24), execute: work)
    }

    private func updateDragPreview(at point: CGPoint, engine: WindowEngine) {
        guard let drag, areas[drag.screen]?.contains(point) == true,
              let row = (CGWindowListCopyWindowInfo(.optionIncludingWindow, drag.id) as? [[String: Any]])?.first,
              let box = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: box),
              abs(frame.width - drag.serverFrame.width) <= 3, abs(frame.height - drag.serverFrame.height) <= 3,
              moved(frame, from: drag.serverFrame) else {
            dragPreview.hide()
            return
        }
        if let drop = proposedDrop(drag.id, on: drag.screen, at: point, engine: engine) {
            let changed = zip(drop.ids, drop.frames).compactMap { id, frame -> TilingDragPreview.Tile? in
                guard id == drag.id || slots[id] != frame else { return nil }
                return previewTile(id, frame: frame, dragged: id == drag.id)
            }
            dragPreview.show(changed)
        } else if let frame = slots[drag.id] {
            dragPreview.show([previewTile(drag.id, frame: frame, dragged: true)])
        } else {
            dragPreview.hide()
        }
    }

    private func previewTile(_ id: CGWindowID, frame: CGRect, dragged: Bool) -> TilingDragPreview.Tile {
        TilingDragPreview.Tile(id: id, frame: frame, appName: live[id]?.app.localizedName ?? "", dragged: dragged)
    }

    private func proposedDrop(_ id: CGWindowID, on screen: String, at point: CGPoint, engine: WindowEngine) -> Drop? {
        guard let group = members[screen], let area = areas[screen],
              let source = group.firstIndex(of: id) else { return nil }
        let frames = group.compactMap { slots[$0] }
        guard frames.count == group.count else { return nil }
        let minimums = group.map { engine.minimumSize(for: live[$0]?.bundleID ?? "") }
        let plan: TilingDrop?
        // The low strip takes 30% of the height, so dragging into that same 30%
        // offers it: the pointer lands where the window will.
        if point.y >= area.maxY - max(110, area.height * 0.30) {
            plan = TilingDrop.bottom(from: source, slots: frames, minimums: minimums, in: area)
        } else if let destination = TilingDrop.destination(at: point, slots: frames, source: source) {
            plan = TilingDrop.plan(from: source, to: destination, slots: frames, minimums: minimums, in: area)
        } else {
            plan = nil
        }
        guard let plan else { return nil }
        return Drop(ids: plan.order.map { group[$0] }, frames: plan.frames)
    }

    func cancelDrag() {
        drag = nil
        dragPoint = nil
        previewWork?.cancel()
        previewWork = nil
        dragPreview.hide()
    }

    func restoreOrder(_ order: [CGWindowID], on screen: String) {
        guard let current = members[screen], Set(current) == Set(order) else { return }
        members[screen] = order
    }

    func rememberExternalPlacement(_ placement: [(LiveWindow, CGRect)]) {
        let changed = Set(placement.compactMap { $0.0.windowID })
        updateSlots(placement)
        for (screen, ids) in members where Set(ids) == changed {
            if let area = areas[screen] {
                saveLayout(Dictionary(placement.compactMap { window, frame in
                    window.windowID.map { ($0, frame) }
                }, uniquingKeysWith: { first, _ in first }), on: screen, area: area)
            }
        }
    }

    private func updateSlots(_ placement: [(LiveWindow, CGRect)]) {
        for (window, frame) in placement {
            guard let id = window.windowID, slots[id] != nil else { continue }
            slots[id] = frame
        }
    }

    func reset() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        cancelDrag()
        slots.removeAll()
        live.removeAll()
        previous = nil
        needsInventory = true
        retryAt = nil
        windowObserver.reset()
        members.removeAll()
        areas.removeAll()
    }

    /// True if another short probe is needed to confirm a membership change.
    func update(using engine: WindowEngine) -> Bool {
        guard NSEvent.pressedMouseButtons == 0 else { return false }
        if drag != nil { cancelDrag() }
        let screens = ScreenInfo.all()
        guard !screens.isEmpty,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let apps = RegularApps.all().filter { !$0.isHidden }
        let eligible = Set(apps.map(\.processIdentifier))
        var visiblePIDs = Set<pid_t>()
        let bounds = screens.map(\.frame)
        var desktop = Desktop(displays: screens.map(\.visible), windows: [:])
        // Windows of other stages sit in the Stage Manager strip, not on the desk.
        let parked = StageManager.parkedWindows(in: rows)
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t, eligible.contains(pid),
                  let id = row[kCGWindowNumber as String] as? CGWindowID, !parked.contains(id),
                  let box = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box),
                  let display = Geometry.bestScreen(for: frame, among: bounds) else { continue }
            desktop.windows[id] = display
            visiblePIDs.insert(pid)
        }
        if desktop != previous {
            previous = desktop
            needsInventory = true
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard needsInventory || retryAt.map({ now >= $0 }) == true else { return false }
        needsInventory = false
        let visibleIDs = Set(desktop.windows.keys)
        if !AX.isTrusted { AX.refreshTrust() }
        guard AX.isTrusted else {
            retryAt = now + 12
            return false
        }
        let inventory = engine.inventory(apps: apps.filter { visiblePIDs.contains($0.processIdentifier) }, visibleIDs: visibleIDs)
        let resolved = Set(inventory.compactMap(\.windowID))
        retryAt = visibleIDs.isSubset(of: resolved) ? nil : now + 15
        let wins = inventory.filter { w in
            guard let id = w.windowID, engine.ledger.entries[id] == nil, !w.isMinimized, !w.app.isHidden else { return false }
            return !isFloating(w) && AX.canTile(w.element)
        }
        windowObserver.update(apps: apps, windows: wins)
        live.removeAll(keepingCapacity: true)
        for window in wins { if let id = window.windowID { live[id] = window } }
        slots = slots.filter { live[$0.key] != nil }
        for (index, screen) in screens.enumerated() {
            let available = wins.filter { desktop.windows[$0.windowID ?? 0] == index }
                .sorted { ($0.windowID ?? 0) < ($1.windowID ?? 0) }
            let fresh = available.compactMap(\.windowID)
            let old = members[screen.uuid] ?? []
            let freshSet = Set(fresh), oldSet = Set(old)
            var ids = old.filter(freshSet.contains) + fresh.filter { !oldSet.contains($0) }
            if old.isEmpty {
                // The first time, every window goes to the tile nearest to where it stands.
                let tiles = Tiler.frames(count: ids.count, kind: ids.count == 3 ? .auto : .grid, in: screen.visible,
                                         mins: ids.map { _ in .zero })
                ids = Tiler.seating(ids.map { live[$0]?.frame ?? .zero }, in: tiles).map { ids[$0] }
            }
            let group = ids.compactMap { live[$0] }
            guard members[screen.uuid] != ids || areas[screen.uuid] != screen.visible else { continue }
            let manual = manualLayouts.last { $0.screen == screen.uuid && $0.area == screen.visible && Set($0.frames.keys) == freshSet }
            let frames = manual.map { layout in ids.compactMap { layout.frames[$0] } } ?? Tiler.frames(count: group.count, kind: group.count == 3 ? .auto : .grid, in: screen.visible,
                                      mins: group.map { engine.minimumSize(for: $0.bundleID) })
            for (window, target) in zip(group, frames) {
                if let id = window.windowID { slots[id] = target }
                engine.move(window, to: target)
            }
            members[screen.uuid] = ids
            areas[screen.uuid] = screen.visible
        }
        return false
    }
}
