import CoreGraphics

/// One horizontal strip of windows for a display. Columns keep the width they were
/// given and the strip continues past the edge of the screen: opening a window
/// scrolls the others along instead of shrinking them.
///
/// Pure model in AX space (y down). Windows that are away for a moment (minimized,
/// hidden, on another desktop or stage) keep their place in `columns` and are listed
/// in `hidden`, so they come back where they were.
public struct ScrollStrip: Equatable, Codable, Sendable {
    public typealias ID = UInt32

    public struct Column: Equatable, Codable, Sendable {
        public var windows: [ID]
        /// Part of the display's width, 0…1.
        public var share: Double
        /// The width before Full Width, so the same key brings it back.
        public var shareBeforeFull: Double?
        /// Windows share the whole column, one in front, instead of splitting its height.
        public var tabbed = false
        /// The window last used in this column.
        public var active: ID?

        public init(_ windows: [ID], share: Double) {
            self.windows = windows
            self.share = share
        }
    }

    /// The layout pictures: how many windows go in each column, repeated along the
    /// strip, and how wide each column is.
    public enum Pattern: String, CaseIterable, Sendable {
        case two, three, twoPlusOne, onePlusTwo, four, five, six, chain

        public var columns: [Int] {
            switch self {
            case .two: [1, 1]
            case .three: [1, 1, 1]
            case .twoPlusOne: [2, 1]
            case .onePlusTwo: [1, 2]
            case .four: [2, 2]
            case .five: [1, 2, 2]
            case .six: [2, 2, 2]
            case .chain: [1]
            }
        }

        public var share: Double { self == .chain ? 0.5 : 1 / Double(columns.count) }
    }

    /// The part of the display windows may use, and what each window needs.
    public struct Space: Equatable, Sendable {
        public var view: CGRect
        public var gap: CGFloat
        public var minimums: [ID: CGSize]
        /// Kept free above the windows of a tabbed column.
        public var tabHeight: CGFloat
        /// Nothing may hang over this side: another display or the Stage Manager strip.
        public var leftClosed: Bool
        public var rightClosed: Bool

        public init(area: CGRect, gap: CGFloat = Tiler.gap, tabHeight: CGFloat = 34, leftClosed: Bool = false,
                    rightClosed: Bool = false, minimums: [ID: CGSize] = [:]) {
            view = area.insetBy(dx: gap, dy: gap)
            self.gap = gap
            self.tabHeight = tabHeight
            self.leftClosed = leftClosed
            self.rightClosed = rightClosed
            self.minimums = minimums
        }
    }

    public static let shares: [Double] = [0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1]
    /// The widths the keyboard steps through; the others are in the menu.
    public static let cycle: [Double] = [1.0 / 3, 0.5, 2.0 / 3, 1]

    public private(set) var columns: [Column] = []
    public private(set) var hidden: Set<ID> = []
    public private(set) var focus: ID?
    /// How far the strip is scrolled, in points. Negative while a narrow column alone is centred.
    public var offset: CGFloat = 0
    /// The window you last gave a width to.
    private var kept: ID?
    /// It got that width while it was alone on the display. Optional: strips saved before
    /// 0.9.5 don't have it.
    private var keptAlone: Bool?
    /// Widths from before a layout picture, for going back to the chain.
    private var looseShares: [ID: Double] = [:]

    public init() {}

    // MARK: Reading

    /// Columns with something to show, each with only the windows that are here.
    public var shown: [Column] {
        columns.compactMap { column in
            var here = column
            here.windows = column.windows.filter { !hidden.contains($0) }
            return here.windows.isEmpty ? nil : here
        }
    }

    /// Order, stacks and widths, without which window was last used.
    public var shape: [Column] { columns.map { var column = $0; column.active = nil; return column } }

    public var isEmpty: Bool { shown.isEmpty }
    public var windows: [ID] { shown.flatMap(\.windows) }
    public func contains(_ id: ID) -> Bool { columns.contains { $0.windows.contains(id) } }

    /// The focused column among the shown ones.
    public var focusedColumn: Int? {
        guard let focus else { return nil }
        return shown.firstIndex { $0.windows.contains(focus) }
    }

    // MARK: Membership

    /// Sets which windows are on the display now. New ones open beside the focused
    /// column, in the order given, at the width in `shares` or else `newShare`; the rest
    /// keep their columns and widths. When the window in use is gone, its neighbour takes
    /// over, and what opens in the same moment takes its place.
    public mutating func sync(present: [ID], existing: Set<ID>? = nil, newShare: Double = 0.5, shares: [ID: Double] = [:]) {
        let before = focusedColumn, used = before.map { shown[$0].windows } ?? []
        if let existing { forget { !existing.contains($0) } }
        let here = Set(present)
        hidden = Set(columns.flatMap(\.windows)).subtracting(here)
        repairFocus(near: before)
        var at = columns.count
        if let focus, let column = columns.firstIndex(where: { $0.windows.contains(focus) }) {
            let closed = !used.isEmpty && Set(used).isDisjoint(with: windows)
            at = closed && (before ?? 0) < shown.count ? column : column + 1
        }
        for id in present where !contains(id) {
            columns.insert(Column([id], share: shares[id] ?? newShare), at: at)
            at += 1
        }
        repairFocus()
    }

    /// Takes over windows as they stand: ones already stacked in a column stay
    /// together. `tidy` rounds each width to the nearest ready-made one. A window alone in
    /// its column gets the width it has in `shares`, if any.
    public mutating func adopt(_ frames: [(ID, CGRect)], in space: Space, tidy: Bool, shares: [ID: Double] = [:]) {
        let new = Set(frames.map(\.0))
        forget(new.contains)
        var built: [(column: Column, frames: [CGRect])] = []
        for (id, frame) in frames.sorted(by: { ($0.1.minX, $0.1.minY) < ($1.1.minX, $1.1.minY) }) {
            if let last = built.last, let first = last.frames.first,
               abs(first.minX - frame.minX) <= 24, abs(first.width - frame.width) <= 40,
               last.frames.allSatisfy({ min($0.maxY, frame.maxY) - max($0.minY, frame.minY) <= 24 }) {
                built[built.count - 1].column.windows.append(id)
                built[built.count - 1].frames.append(frame)
            } else {
                let raw = Double((frame.width + space.gap) / max(1, space.view.width + space.gap))
                let nearest = Self.shares.min { abs($0 - raw) < abs($1 - raw) } ?? 0.5
                built.append((Column([id], share: tidy || abs(nearest - raw) < 0.02 ? nearest : min(1, max(0.15, raw))), [frame]))
            }
        }
        for i in built.indices where built[i].column.windows.count == 1 {
            if let share = shares[built[i].column.windows[0]] { built[i].column.share = share }
        }
        let at = focus.flatMap { id in columns.firstIndex { $0.windows.contains(id) } }.map { $0 + 1 } ?? columns.count
        columns.insert(contentsOf: built.map(\.column), at: at)
        repairFocus()
    }

    /// Takes a window off the strip; the gap closes.
    public mutating func remove(_ id: ID) {
        let before = focusedColumn
        forget { $0 == id }
        if focus == nil, let before {
            let left = shown
            if !left.isEmpty { focusShown(min(before, left.count - 1)) }
        }
    }

    /// Adds one window beside the focused column.
    public mutating func add(_ id: ID, share: Double = 0.5) {
        forget { $0 == id }
        insert(Column([id], share: share), after: focus)
        setFocus(id)
    }

    private mutating func insert(_ column: Column, after anchor: ID?) {
        let at = anchor.flatMap { id in columns.firstIndex { $0.windows.contains(id) } }.map { $0 + 1 } ?? columns.count
        columns.insert(column, at: at)
    }

    private mutating func forget(_ gone: (ID) -> Bool) {
        for i in columns.indices { columns[i].windows.removeAll(where: gone) }
        columns.removeAll { $0.windows.isEmpty }
        hidden = hidden.filter { !gone($0) }
        looseShares = looseShares.filter { !gone($0.key) }
        if let id = focus, gone(id) { focus = nil }
        if let id = kept, gone(id) { kept = nil }
    }

    private mutating func repairFocus(near index: Int? = nil) {
        if let focus, contains(focus), !hidden.contains(focus) { return }
        focus = nil
        focusShown(min(index ?? 0, shown.count - 1))
    }

    // MARK: Focus

    public mutating func setFocus(_ id: ID) {
        guard let i = columns.firstIndex(where: { $0.windows.contains(id) }) else { return }
        focus = id
        columns[i].active = id
    }

    private mutating func focusShown(_ index: Int) {
        let all = shown
        guard all.indices.contains(index) else { return }
        let column = all[index]
        setFocus(column.active.flatMap { column.windows.contains($0) ? $0 : nil } ?? column.windows[0])
    }

    /// One column to the left (-1) or right (1); stops at the ends.
    @discardableResult
    public mutating func focusColumn(by step: Int) -> Bool {
        guard let now = focusedColumn, shown.indices.contains(now + step) else { return false }
        focusShown(now + step)
        return true
    }

    /// The column with this number, counted from 0.
    @discardableResult
    public mutating func focusColumn(at index: Int) -> Bool {
        guard shown.indices.contains(index) else { return false }
        focusShown(index)
        return true
    }

    /// Up (-1) or down (1) in a stack; tabs go round.
    @discardableResult
    public mutating func focusWindow(by step: Int) -> Bool {
        guard let focus, let c = focusedColumn else { return false }
        let column = shown[c]
        guard column.windows.count > 1, let i = column.windows.firstIndex(of: focus) else { return false }
        let n = column.windows.count
        let next = column.tabbed ? (i + step + n) % n : i + step
        guard column.windows.indices.contains(next) else { return false }
        setFocus(column.windows[next])
        return true
    }

    // MARK: Moving

    /// Swaps the focused column with its neighbour.
    @discardableResult
    public mutating func moveColumn(by step: Int) -> Bool {
        guard let c = focusedColumn, shown.indices.contains(c + step),
              let a = index(of: shown[c]), let b = index(of: shown[c + step]) else { return false }
        columns.swapAt(a, b)
        return true
    }

    /// Moves the column of a window to another place among those shown. The window in use
    /// stays the one in use.
    @discardableResult
    public mutating func moveColumn(of id: ID, to place: Int) -> Bool {
        let all = shown
        guard let from = all.firstIndex(where: { $0.windows.contains(id) }), all.indices.contains(place), place != from,
              let at = index(of: all[from]) else { return false }
        let column = columns.remove(at: at)
        guard let beside = index(of: all[place]) else { columns.insert(column, at: at); return false }
        columns.insert(column, at: place > from ? beside + 1 : beside)
        return true
    }

    /// The place a mark dragged along a row takes: it changes once the mark covers half
    /// of a neighbour.
    /// - Parameters:
    ///   - start: where the dragged mark starts now, from the start of the row.
    ///   - others: the widths of the other marks, in order.
    public static func place(at start: CGFloat, among others: [CGFloat], gap: CGFloat) -> Int {
        var x: CGFloat = 0, place = 0
        for width in others {
            if x + width / 2 < start { place += 1 }
            x += width + gap
        }
        return place
    }

    /// Joins the focused window to the column on its left, or on its right when it is
    /// already the first.
    @discardableResult
    public mutating func stack() -> Bool {
        guard let focus, let c = focusedColumn, shown.count > 1 else { return false }
        let target = shown[c > 0 ? c - 1 : 1].windows[0]
        return stack(focus, onto: target)
    }

    @discardableResult
    public mutating func stack(_ id: ID, onto target: ID) -> Bool {
        guard id != target, let from = columns.firstIndex(where: { $0.windows.contains(id) }),
              !columns[from].windows.contains(target) else { return false }
        columns[from].windows.removeAll { $0 == id }
        guard let to = columns.firstIndex(where: { $0.windows.contains(target) }) else { return false }
        columns[to].windows.append(id)
        columns.removeAll { $0.windows.isEmpty }
        setFocus(id)
        return true
    }

    /// Takes the focused window out of its stack, into a column of its own.
    @discardableResult
    public mutating func unstack() -> Bool {
        guard let focus, let i = columns.firstIndex(where: { $0.windows.contains(focus) }),
              columns[i].windows.count > 1 else { return false }
        columns[i].windows.removeAll { $0 == focus }
        if columns[i].windows.count < 2 { columns[i].tabbed = false }
        columns.insert(Column([focus], share: columns[i].share), at: i + 1)
        setFocus(focus)
        return true
    }

    @discardableResult
    public mutating func toggleTabs() -> Bool {
        guard let focus, let i = columns.firstIndex(where: { $0.windows.contains(focus) }),
              columns[i].windows.count > 1 else { return false }
        columns[i].tabbed.toggle()
        return true
    }

    // MARK: Widths

    /// The width of each shown column as you see it: columns that together leave room on
    /// the display grow to fill it, each in proportion to its own width. So does a column
    /// alone, unless you gave it a width while it was.
    public var filledShares: [Double] { Self.filled(shown.map(\.share), to: 1, keeping: keptColumn) }

    /// The column you last gave a width, among the shown ones: it keeps that width and the
    /// others take the room left.
    private var keptColumn: Int? {
        let all = shown
        guard let kept, all.count > 1 || keptAlone == true else { return nil }
        return all.firstIndex { $0.windows.contains(kept) }
    }

    private static func filled(_ sizes: [Double], to room: Double, keeping kept: Int?) -> [Double] {
        let fixed = kept.map { sizes[$0] } ?? 0, growing = sizes.reduce(0, +) - fixed
        guard growing > 0, fixed + growing < room else { return sizes }
        return sizes.enumerated().map { $0.offset == kept ? $0.element : $0.element * (room - fixed) / growing }
    }

    private mutating func keep(_ id: ID) {
        kept = id
        keptAlone = shown.count == 1
    }

    public mutating func setShare(_ share: Double) {
        guard let focus, let i = columns.firstIndex(where: { $0.windows.contains(focus) }) else { return }
        columns[i].share = min(1, max(0.1, share))
        columns[i].shareBeforeFull = nil
        keep(focus)
    }

    /// The next ready-made width, going round.
    public mutating func cycleShare(by step: Int = 1) {
        guard let c = focusedColumn else { return }
        let now = filledShares[c]
        let next: Double
        if step > 0 { next = Self.cycle.first { $0 > now + 0.01 } ?? Self.cycle[0] }
        else { next = Self.cycle.last { $0 < now - 0.01 } ?? Self.cycle[Self.cycle.count - 1] }
        setShare(next)
    }

    public mutating func toggleFull() {
        guard let focus, let c = focusedColumn, let i = columns.firstIndex(where: { $0.windows.contains(focus) }) else { return }
        if filledShares[c] > 0.99 {
            columns[i].share = columns[i].shareBeforeFull ?? (columns[i].share > 0.99 ? 0.5 : columns[i].share)
            columns[i].shareBeforeFull = nil
            // Alone it would fill the display again.
            if shown.count == 1 { keep(focus) }
        } else {
            columns[i].shareBeforeFull = columns[i].share
            columns[i].share = 1
        }
    }

    // MARK: Layout pictures

    /// Rebuilds the columns to a picture, repeated for as many windows as there are.
    public mutating func apply(_ pattern: Pattern, in space: Space) {
        let all = shown
        guard !all.isEmpty else { return }
        kept = nil
        if pattern != .chain {
            for column in all where column.windows.count == 1 && looseShares[column.windows[0]] == nil {
                looseShares[column.windows[0]] = column.share
            }
        }
        var left = all.flatMap(\.windows)[...]
        var built: [Column] = []
        while !left.isEmpty {
            let count = pattern.columns[built.count % pattern.columns.count]
            let group = Array(left.prefix(count))
            left = left.dropFirst(count)
            let share = pattern == .chain ? looseShares[group[0]] ?? pattern.share : pattern.share
            built.append(Column(group, share: share))
        }
        if pattern == .chain { looseShares = [:] }
        // Windows that are away keep a column of their own, after the ones in view.
        let away = columns.flatMap { column in
            column.windows.filter(hidden.contains).map { Column([$0], share: column.share) }
        }
        columns = built + away
        if let focus { setFocus(focus) }
        // Turn to the page the focused window is on.
        if let c = focusedColumn, pattern != .chain {
            let first = c / pattern.columns.count * pattern.columns.count
            let spans = spans(in: space)
            if spans.indices.contains(first) { offset = spans[first].start }
        }
        reveal(in: space)
    }

    private func index(of column: Column) -> Int? {
        columns.firstIndex { $0.windows.contains(column.windows[0]) }
    }

    // MARK: Geometry

    /// Where each shown column starts and ends on the strip, from 0.
    private func spans(in space: Space) -> [(start: CGFloat, end: CGFloat)] {
        var widths = shown.map { column in
            let wanted = CGFloat(column.share) * (space.view.width + space.gap) - space.gap
            let needed = column.windows.map { space.minimums[$0]?.width ?? 0 }.max() ?? 0
            return min(space.view.width, max(wanted, needed)).rounded()
        }
        // Columns leave no wallpaper at the sides (see `filledShares`).
        let room = space.view.width + space.gap, keptColumn = keptColumn
        let filled = Self.filled(widths.map { Double($0 + space.gap) }, to: Double(room), keeping: keptColumn)
        if widths.reduce(0, { $0 + $1 + space.gap }) < room,
           let last = widths.indices.last(where: { $0 != keptColumn }) {
            widths = filled.map { CGFloat($0).rounded(.down) - space.gap }
            widths[last] += room - widths.reduce(0) { $0 + $1 + space.gap }
        }
        var x: CGFloat = 0
        return widths.map { width in
            defer { x += width + space.gap }
            return (x, x + width)
        }
    }

    public func length(in space: Space) -> CGFloat { spans(in: space).last?.end ?? 0 }

    /// Every shown window's frame with the strip scrolled to `offset`, including those
    /// past the edges of the display (see `resting`).
    public func frames(in space: Space) -> [ID: CGRect] {
        var result: [ID: CGRect] = [:]
        for (column, span) in zip(shown, spans(in: space)) {
            let x = (space.view.minX + span.start - offset).rounded()
            let width = span.end - span.start
            if column.tabbed, column.windows.count > 1 {
                let frame = CGRect(x: x, y: space.view.minY + space.tabHeight, width: width,
                                   height: space.view.height - space.tabHeight)
                for id in column.windows { result[id] = frame }
                continue
            }
            let heights = Self.heights(column.windows.map { space.minimums[$0]?.height ?? 0 },
                                       total: space.view.height, gap: space.gap)
            var y = space.view.minY
            for (id, height) in zip(column.windows, heights) {
                result[id] = CGRect(x: x, y: y, width: width, height: height)
                y += height + space.gap
            }
        }
        return result
    }

    /// The bar above each tabbed column, and its windows.
    public func tabBars(in space: Space) -> [(frame: CGRect, windows: [ID], active: ID)] {
        zip(shown, spans(in: space)).compactMap { column, span in
            guard column.tabbed, column.windows.count > 1 else { return nil }
            let frame = CGRect(x: (space.view.minX + span.start - offset).rounded(), y: space.view.minY,
                               width: span.end - span.start, height: space.tabHeight - 6)
            let active = column.active.flatMap { column.windows.contains($0) ? $0 : nil } ?? column.windows[0]
            return (frame, column.windows, active)
        }
    }

    /// Even heights, except that a window needing more gets it from the others.
    static func heights(_ minimums: [CGFloat], total: CGFloat, gap: CGFloat) -> [CGFloat] {
        let n = minimums.count
        guard n > 1 else { return [total] }
        let room = total - gap * CGFloat(n - 1)
        let even = (room / CGFloat(n)).rounded(.down)
        guard minimums.contains(where: { $0 > even }), minimums.reduce(0, +) <= room else {
            return Array(repeating: even, count: n - 1) + [room - even * CGFloat(n - 1)]
        }
        var fixed: [Int: CGFloat] = [:]
        while true {
            let share = (room - fixed.values.reduce(0, +)) / CGFloat(max(1, n - fixed.count))
            let tall = minimums.indices.filter { fixed[$0] == nil && minimums[$0] > share }
            if tall.isEmpty { return minimums.indices.map { (fixed[$0] ?? share).rounded(.down) } }
            for i in tall { fixed[i] = minimums[i] }
        }
    }

    private func limits(in space: Space) -> ClosedRange<CGFloat> {
        let length = length(in: space)
        // A column alone, narrower than the display, sits in the middle of it.
        if length <= space.view.width { let middle = ((length - space.view.width) / 2).rounded(); return middle...middle }
        return 0...(length - space.view.width)
    }

    /// Scrolls as little as possible so the focused column is fully in view.
    public mutating func reveal(in space: Space) {
        // Company came: the next time it's alone it fills the display.
        if keptAlone == true, shown.count > 1 { keptAlone = nil }
        let limits = limits(in: space)
        let spans = spans(in: space)
        if let c = focusedColumn {
            if spans[c].start < offset { offset = spans[c].start }
            if spans[c].end > offset + space.view.width { offset = spans[c].end - space.view.width }
        }
        offset = min(limits.upperBound, max(limits.lowerBound, offset))
        guard limits.lowerBound < limits.upperBound else { return }
        // Where nothing may hang over an edge, start or end exactly at a column, so a
        // cut one doesn't have to step aside and leave a hole.
        if space.leftClosed {
            offset = spans.first { $0.start >= offset - 1 }?.start ?? offset
        } else if space.rightClosed {
            let end = spans.last { $0.end <= offset + space.view.width + 1 }?.end ?? 0
            offset = max(0, end - space.view.width)
        }
    }

    /// Puts the focused column in the middle, as far as the strip allows.
    public mutating func center(in space: Space) {
        guard let c = focusedColumn else { return }
        let span = spans(in: space)[c]
        let limits = limits(in: space)
        offset = min(limits.upperBound, max(limits.lowerBound, ((span.start + span.end - space.view.width) / 2).rounded()))
    }

    /// Follows a finger; past the ends it drags along with resistance.
    public func dragged(to wanted: CGFloat, in space: Space) -> CGFloat {
        let limits = limits(in: space)
        if wanted < limits.lowerBound { return limits.lowerBound - (limits.lowerBound - wanted) * 0.25 }
        if wanted > limits.upperBound { return limits.upperBound + (wanted - limits.upperBound) * 0.25 }
        return wanted
    }

    /// Keeps a wheel or finger from piling up distance past the ends, which it would
    /// have to undo before the strip came back.
    public func withinReach(_ wanted: CGFloat, in space: Space) -> CGFloat {
        let limits = limits(in: space), slack = space.view.width * 0.3
        return min(limits.upperBound + slack, max(limits.lowerBound - slack, wanted))
    }

    /// Lands after a swipe: the nearest place where a column meets an edge, going a
    /// little further the faster the fingers were. `lean` (-1 or 1) favours the next
    /// place that way, so a short turn of a wheel is enough for one column. Focus moves
    /// to a column in view.
    public mutating func land(velocity: CGFloat, lean: CGFloat = 0, in space: Space) {
        let limits = limits(in: space)
        let spans = spans(in: space)
        guard !spans.isEmpty else { return }
        let reach = spans.map { $0.end - $0.start }.reduce(0, +) / CGFloat(spans.count) * 0.35
        let aim = min(limits.upperBound, max(limits.lowerBound, offset + velocity * 0.18 + lean * reach))
        let stops = spans.map(\.start) + spans.map { $0.end - space.view.width }
        let valid = (stops + [limits.lowerBound, limits.upperBound]).filter(limits.contains)
        offset = valid.min { abs($0 - aim) < abs($1 - aim) } ?? aim
        let inView = spans.indices.filter { spans[$0].start >= offset - 1 && spans[$0].end <= offset + space.view.width + 1 }
        if let c = focusedColumn, inView.contains(c) {} else if !inView.isEmpty {
            // The column nearest to where the focus was.
            let from = focusedColumn ?? inView[0]
            focusShown(inView.min { abs($0 - from) < abs($1 - from) } ?? inView[0])
        }
        reveal(in: space)
    }

    /// The columns fully in view, by number.
    public func columnsInView(in space: Space) -> [Int] {
        spans(in: space).enumerated().filter {
            $0.element.start >= offset - 1 && $0.element.end <= offset + space.view.width + 1
        }.map(\.offset)
    }

    // MARK: Dropping

    public enum Drop: Equatable, Sendable { case stay, before(ID), after(ID), above(ID), below(ID) }

    /// What letting go of a dragged window at `point` does. Near the side of a column it
    /// goes beside it, elsewhere over it above or below the window there. A window that
    /// takes most of the display has nothing beside it to aim at, so the sides and the
    /// bottom of its own place bring its neighbour in. The window may come from another
    /// display.
    /// - Parameter moved: how far the window was dragged sideways. Picking up a wide
    ///   window by the end of its title bar isn't yet asking for that side.
    public func drop(_ id: ID, at point: CGPoint, moved: CGFloat = 0, in space: Space) -> Drop {
        let all = shown, spans = spans(in: space)
        // The very edge of the display belongs to the column there, not to one out of view.
        let local = min(space.view.maxX, max(space.view.minX, point.x)) - space.view.minX + offset
        guard !all.isEmpty else { return .stay }
        let from = all.firstIndex { $0.windows.contains(id) }
        let i = spans.firstIndex { local <= $0.end + space.gap / 2 } ?? spans.count - 1
        let width = spans[i].end - spans[i].start
        let part = (local - spans[i].start) / max(1, width)
        if i == from, all[i].windows.count == 1 {
            guard all.count > 1, width > space.view.width * 0.6 else { return .stay }
            let previous = i > 0 ? all[i - 1].windows[0] : nil, next = i + 1 < all.count ? all[i + 1].windows[0] : nil
            if part < 0.3, moved < -30 { return .before(next ?? previous!) }
            if part > 0.7, moved > 30 { return .after(previous ?? next!) }
            if point.y > space.view.minY + space.view.height * 0.7 { return .below(previous ?? next!) }
            return .stay
        }
        // Beside a neighbour on the side where the window already is changes nothing, so
        // that side is narrower.
        let left = i == from ? 0.2 : from == i - 1 ? 0.15 : 0.3, right = i == from ? 0.2 : from == i + 1 ? 0.15 : 0.3
        let other = all[i].windows.first { $0 != id }!
        if part < left { return .before(other) }
        if part > 1 - right { return .after(other) }
        if all[i].tabbed, all[i].windows.count > 1 { return i == from ? .stay : .below(all[i].windows.last!) }
        let frames = frames(in: space)
        let under = all[i].windows.last { (frames[$0]?.minY ?? 0) <= point.y } ?? all[i].windows[0]
        guard under != id, let frame = frames[under] else { return .stay }
        return point.y < frame.midY ? .above(under) : .below(under)
    }

    /// Puts a window where it was let go and scrolls there. Two windows side by side
    /// share the display when their widths don't fit on it together.
    /// - Parameter share: the width for a window that isn't on this strip yet.
    public mutating func place(_ id: ID, _ drop: Drop, share: Double = 0.5, in space: Space) {
        let from = columns.firstIndex { $0.windows.contains(id) }
        let target: ID
        switch drop {
        case .stay: target = id
        case .before(let other), .after(let other), .above(let other), .below(let other): target = other
        }
        guard target != id, contains(target) else {
            if from == nil { add(id, share: share) }
            reveal(in: space)
            return
        }
        let own = from.map { columns[$0].share } ?? share
        if let from {
            columns[from].windows.removeAll { $0 == id }
            if columns[from].windows.count < 2 { columns[from].tabbed = false }
            columns.removeAll { $0.windows.isEmpty }
        }
        guard let to = columns.firstIndex(where: { $0.windows.contains(target) }),
              let row = columns[to].windows.firstIndex(of: target) else { return }
        switch drop {
        case .above: columns[to].windows.insert(id, at: row)
        case .below: columns[to].windows.insert(id, at: row + 1)
        case .before: columns.insert(Column([id], share: own), at: to)
        default: columns.insert(Column([id], share: own), at: to + 1)
        }
        setFocus(id)
        if case .before = drop { pair(id, target, in: space) }
        if case .after = drop { pair(id, target, in: space) }
        reveal(in: space)
    }

    /// Makes room on the display for both columns, and scrolls to them.
    private mutating func pair(_ id: ID, _ other: ID, in space: Space) {
        guard let a = columns.firstIndex(where: { $0.windows.contains(id) }),
              let b = columns.firstIndex(where: { $0.windows.contains(other) }) else { return }
        func least(_ column: Column) -> Double {
            let width = column.windows.map { space.minimums[$0]?.width ?? 0 }.max() ?? 0
            return width > 0 ? Double((width + space.gap) / (space.view.width + space.gap)) : 0.1
        }
        let leastA = least(columns[a]), leastB = least(columns[b])
        if columns[a].share + columns[b].share > 1.005, leastA + leastB <= 1 {
            // A narrow one keeps its width and the other takes the rest; two wide ones
            // get half each.
            let wanted = columns[b].share <= 0.5 ? 1 - columns[b].share : min(0.5, columns[a].share)
            let share = min(1 - leastB, max(leastA, wanted))
            columns[a].share = share
            columns[b].share = 1 - share
            columns[a].shareBeforeFull = nil
            columns[b].shareBeforeFull = nil
            kept = nil
        }
        let all = shown, spans = spans(in: space)
        let both = all.indices.filter { all[$0].windows.contains(id) || all[$0].windows.contains(other) }.map { spans[$0] }
        guard let start = both.first?.start, let end = both.last?.end, end - start <= space.view.width + 1 else { return }
        if end > offset + space.view.width { offset = end - space.view.width }
        if start < offset { offset = start }
    }

    // MARK: Off screen

    /// Where a window really goes: its place on the strip while it can be seen, or a
    /// corner of its own display once it is past the edge. A window hanging over a
    /// closed side steps aside too, so it never lands on the next display or over the
    /// Stage Manager strip; while the strip moves it waits at that edge instead, and
    /// the next column slides over it.
    ///
    /// `keeps` is how much of a window macOS insists on showing: a point, or a good
    /// part of it with Stage Manager on.
    public static func resting(_ frame: CGRect, area: CGRect, space: Space, otherScreens: [CGRect],
                               keeps: CGFloat = 1, moving: Bool = false) -> CGPoint {
        let visible = min(frame.maxX, area.maxX) - max(frame.minX, area.minX)
        let least = moving ? 1 : max(1, min(keeps, frame.width) - 1)
        if visible > least {
            let cutLeft = space.leftClosed && frame.minX < area.minX - 1
            let cutRight = space.rightClosed && frame.maxX > area.maxX + 1
            if !cutLeft, !cutRight { return frame.origin }
            if moving { return CGPoint(x: cutLeft ? space.view.minX : space.view.maxX - frame.width, y: frame.minY) }
        }
        guard keeps > 1 else { return Geometry.parkingOrigin(windowSize: frame.size, screen: area, otherScreens: otherScreens) }
        let part = min(keeps, frame.width)
        let x = !space.rightClosed ? area.maxX - part : !space.leftClosed ? area.minX + part - frame.width : area.maxX - frame.width
        return CGPoint(x: x, y: area.maxY - 1)
    }
}
