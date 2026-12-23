import CoreGraphics
import Testing
@testable import RoomsCore

@Test func draggingAcrossSeveralSlotsShiftsEveryWindowInBetween() throws {
    let screen = CGRect(x: 0, y: 0, width: 1680, height: 960)
    let slots = Tiler.frames(count: 4, kind: .grid, in: screen)
    let drop = try #require(TilingDrop.plan(from: 0, to: 3, slots: slots,
                                          minimums: Array(repeating: .zero, count: 4), in: screen))
    #expect(drop.order == [1, 2, 3, 0])
    #expect(drop.frames == slots)
    #expect(TilingDrop.plan(from: 1, to: 1, slots: slots,
                           minimums: Array(repeating: .zero, count: 4), in: screen) == nil)
}

@Test func droppingAWideWindowReflowsTheTilesToFit() throws {
    let screen = CGRect(x: 0, y: 0, width: 1680, height: 960)
    let slots = try #require(Tiler.splitFrames(in: screen, count: 3))
    let minimums = [CGSize(width: 920, height: 320), .zero, .zero]
    let drop = try #require(TilingDrop.plan(from: 0, to: 2, slots: slots, minimums: minimums, in: screen))
    #expect(drop.order == [1, 2, 0])
    #expect(drop.frames[2].width >= 920)
    #expect(Tiler.isClean(drop.frames, in: screen))
}

@Test func bottomPlacementMakesTheDraggedWindowShorterAndReflowsNeighbors() throws {
    let area = CGRect(x: 0, y: 30, width: 1680, height: 920)
    let slots = Tiler.frames(count: 3, kind: .focus, in: area)
    let drop = try #require(TilingDrop.bottom(from: 0, slots: slots, minimums: [.zero, .zero, .zero], in: area))
    #expect(drop.order == [1, 2, 0])
    #expect(drop.frames[2].height < slots[0].height)
    #expect(drop.frames[2].maxY == area.maxY - Tiler.gap)
    #expect(drop.frames[0].maxY + Tiler.gap <= drop.frames[2].minY)
    #expect(Tiler.isClean(drop.frames, in: area))
}

@Test func gapsAcceptTheNearestSlotWithATieFavoringAnotherWindow() {
    let slots = [CGRect(x: 0, y: 0, width: 100, height: 100),
                 CGRect(x: 100 + Tiler.gap, y: 0, width: 100, height: 100)]
    #expect(TilingDrop.destination(at: CGPoint(x: 100 + Tiler.gap / 2, y: 50), slots: slots, source: 0) == 1)
    #expect(TilingDrop.destination(at: CGPoint(x: 104, y: 50), slots: slots, source: 0) == 0)
    #expect(TilingDrop.destination(at: CGPoint(x: 100 + Tiler.gap / 2, y: 120), slots: slots, source: 0) == nil)
}

@Test func bottomPlacementAcceptsASideWindowAlreadyAtMinimumHeight() throws {
    let area = CGRect(x: 0, y: 25, width: 1440, height: 840)
    let slots = Tiler.frames(count: 3, kind: .focus, in: area)
    let minimums = [CGSize.zero, CGSize(width: 400, height: slots[1].height), CGSize.zero]
    let drop = try #require(TilingDrop.bottom(from: 1, slots: slots, minimums: minimums, in: area))
    #expect(drop.order.last == 1)
    #expect(drop.frames.last?.height == slots[1].height)
    #expect(Tiler.isClean(drop.frames, in: area))
}
