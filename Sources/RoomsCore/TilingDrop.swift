import CoreGraphics

/// Inserts a window at another tile and returns the windows in their new slot order.
public struct TilingDrop: Equatable {
    public let order: [Int]
    public let frames: [CGRect]

    public static func destination(at point: CGPoint, slots: [CGRect], source: Int) -> Int? {
        if let exact = slots.firstIndex(where: { $0.contains(point) }) { return exact }
        let reach = Tiler.gap / 2 + 1
        var nearest: (index: Int, distance: CGFloat)?
        for (index, frame) in slots.enumerated() {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            let distance = hypot(dx, dy)
            guard distance <= reach else { continue }
            if let nearest, distance > nearest.distance || (distance == nearest.distance && index == source) { continue }
            nearest = (index, distance)
        }
        return nearest?.index
    }

    public static func bottom(from source: Int, slots: [CGRect], minimums: [CGSize], in area: CGRect) -> TilingDrop? {
        guard slots.indices.contains(source), minimums.count == slots.count, slots.count > 1 else { return nil }
        let gap = Tiler.gap
        let usable = area.insetBy(dx: gap, dy: gap)
        let height = max(minimums[source].height, (usable.height * 0.30).rounded())
        guard height >= 100, height <= usable.height / 2,
              minimums[source].width <= usable.width else { return nil }
        let low = CGRect(x: usable.minX, y: usable.maxY - height, width: usable.width, height: height)
        let upperArea = CGRect(x: area.minX, y: area.minY, width: area.width, height: low.minY - area.minY)
        let upperOrder = slots.indices.filter { $0 != source }
        let upperMinimums = upperOrder.map { minimums[$0] }
        let kinds: [LayoutKind] = upperOrder.count == 3 ? [.focus, .columns, .grid, .rows] : [.columns, .grid, .focus, .rows]
        for kind in kinds where Tiler.fits(count: upperOrder.count, kind: kind, in: upperArea, mins: upperMinimums) {
            let frames = Tiler.frames(count: upperOrder.count, kind: kind, in: upperArea, mins: upperMinimums) + [low]
            if Tiler.isClean(frames, in: area) {
                return TilingDrop(order: upperOrder + [source], frames: frames)
            }
        }
        return nil
    }

    public static func plan(from source: Int, to destination: Int, slots: [CGRect],
                            minimums: [CGSize], in area: CGRect) -> TilingDrop? {
        guard source != destination, slots.indices.contains(source),
              slots.indices.contains(destination), minimums.count == slots.count else { return nil }
        var order = Array(slots.indices)
        order.remove(at: source)
        order.insert(source, at: destination)
        let orderedMinimums = order.map { minimums[$0] }

        func fits(_ frames: [CGRect]) -> Bool {
            frames.count == order.count && Tiler.isClean(frames, in: area)
                && zip(frames, orderedMinimums).allSatisfy { frame, minimum in
                    frame.width >= minimum.width - 1 && frame.height >= minimum.height - 1
                }
        }

        // Keep manual splits whenever the new occupants fit. Otherwise reflow the
        // group, giving apps their minimums while keeping the requested order.
        if fits(slots) { return TilingDrop(order: order, frames: slots) }
        let kinds: [LayoutKind] = slots.count == 3 ? [.focus, .columns, .grid] : [.grid, .columns, .focus]
        for kind in kinds {
            let frames = Tiler.frames(count: order.count, kind: kind, in: area, mins: orderedMinimums)
            if fits(frames) { return TilingDrop(order: order, frames: frames) }
        }
        return nil
    }
}
