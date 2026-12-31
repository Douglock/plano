import CoreGraphics
import Foundation
import Testing
@testable import RoomsCore

private let area = CGRect(x: 0, y: 30, width: 1512, height: 900)
private let space = ScrollStrip.Space(area: area)

private func strip(_ ids: [UInt32], share: Double = 0.5) -> ScrollStrip {
    var strip = ScrollStrip()
    strip.sync(present: ids, newShare: share)
    strip.reveal(in: space)
    return strip
}

@Test func openingAWindowNeverResizesTheOthers() {
    var s = strip([1, 2, 3])
    let before = s.frames(in: space)
    s.setFocus(1)
    s.sync(present: [1, 2, 3, 4])
    let after = s.frames(in: space)
    #expect(s.shown.map(\.windows) == [[1], [4], [2], [3]])
    for id: UInt32 in [1, 2, 3] { #expect(before[id]?.size == after[id]?.size) }
}

@Test func twoHalvesAndThreeThirdsFillTheDisplayExactly() {
    for (ids, share) in [([1, 2] as [UInt32], 0.5), ([1, 2, 3], 1.0 / 3)] {
        let frames = strip(ids, share: share).frames(in: space).values.sorted { $0.minX < $1.minX }
        #expect(abs(frames.first!.minX - space.view.minX) <= 1)
        #expect(abs(frames.last!.maxX - space.view.maxX) <= 2)
        #expect(Tiler.isClean(Array(frames), in: area))
    }
}

@Test func focusScrollsOnlyAsFarAsNeeded() {
    var s = strip([1, 2, 3, 4])
    #expect(s.offset == 0)
    s.focusColumn(by: 1)
    s.reveal(in: space)
    #expect(s.offset == 0)
    s.focusColumn(by: 1)
    s.reveal(in: space)
    let frame = s.frames(in: space)[3]!
    #expect(abs(frame.maxX - space.view.maxX) <= 1)
    let done1 = s.focusColumn(at: 3)
    #expect(done1)
    let done2 = s.focusColumn(by: 1)
    #expect(!done2)
    let done3 = s.focusColumn(at: 0)
    #expect(done3)
    s.reveal(in: space)
    #expect(s.offset == 0)
}

@Test func aWindowAloneFillsTheDisplay() {
    var s = strip([1])
    #expect(s.frames(in: space)[1] == space.view)
    // Given a width while alone, it keeps it, in the middle.
    s.setShare(0.5)
    s.reveal(in: space)
    var frame = s.frames(in: space)[1]!
    #expect(abs(frame.midX - space.view.midX) <= 1 && frame.width < space.view.width * 0.51)
    s.toggleFull()
    s.reveal(in: space)
    #expect(s.frames(in: space)[1] == space.view)
    s.toggleFull()
    s.reveal(in: space)
    #expect(s.frames(in: space)[1] == frame)
    // Once another one came and went, it fills the display again.
    s.sync(present: [1, 2], existing: [1, 2])
    s.reveal(in: space)
    s.setFocus(1)
    s.setShare(0.3)
    s.sync(present: [1], existing: [1])
    s.reveal(in: space)
    #expect(s.frames(in: space)[1] == space.view)
    // The full width key leaves it at its own width.
    s.toggleFull()
    s.reveal(in: space)
    frame = s.frames(in: space)[1]!
    #expect(abs(frame.width - 0.3 * (space.view.width + space.gap) + space.gap) <= 1)
}

@Test func aStripSavedByAnOlderVersionStillOpens() throws {
    let old = #"{"columns":[{"windows":[7],"share":0.4,"tabbed":false}],"hidden":[],"looseShares":[],"offset":-40}"#
    let s = try JSONDecoder().decode(ScrollStrip.self, from: Data(old.utf8))
    #expect(s.frames(in: space)[7]?.width == space.view.width)
}

@Test func columnsThatLeaveRoomGrowToFillTheDisplay() {
    let wide = ScrollStrip.Space(area: CGRect(x: 0, y: 30, width: 3440, height: 1331))
    var s = ScrollStrip()
    s.sync(present: [1, 2], shares: [1: 0.31, 2: 0.45])
    s.reveal(in: wide)
    var frames = s.frames(in: wide)
    #expect(frames[1]!.minX == wide.view.minX && frames[2]!.maxX == wide.view.maxX)
    #expect(frames[2]!.minX - frames[1]!.maxX == wide.gap)
    #expect(abs(frames[1]!.width / frames[2]!.width - 0.31 / 0.45) < 0.01)
    // Their own widths come back once there is no room left.
    s.sync(present: [1, 2, 3], shares: [3: 0.5])
    #expect(s.shown.map(\.share).sorted() == [0.31, 0.45, 0.5])
    #expect(abs(s.frames(in: wide)[1]!.width - 0.31 * (wide.view.width + wide.gap) + wide.gap) <= 1)
    // A window that needs more than its share keeps what it needs, and nothing hangs over.
    var tight = wide
    tight.minimums = [1: CGSize(width: 1500, height: 0)]
    s.sync(present: [1, 2], existing: [1, 2])
    s.setFocus(1)
    s.reveal(in: tight)
    frames = s.frames(in: tight)
    #expect(frames[1]!.width >= 1500 && frames[1]!.minX == wide.view.minX && frames[2]!.maxX == wide.view.maxX)
}

@Test func aWidthYouAskForIsTheOneYouGet() {
    var s = strip([1, 2], share: 1.0 / 3)
    #expect(s.filledShares == [0.5, 0.5])
    // The key goes on from the width in view, so each press shows.
    s.cycleShare()
    #expect(s.filledShares[0] == 2.0 / 3)
    s.setShare(0.3)
    #expect(abs(s.filledShares[0] - 0.3) < 0.0001 && abs(s.filledShares[1] - 0.7) < 0.0001)
    #expect(abs(s.frames(in: space)[1]!.width - 0.3 * (space.view.width + space.gap) + space.gap) <= 1)
    // Growing it again takes the room back from the other one, down to its own width.
    s.setShare(0.6)
    #expect(abs(s.filledShares[1] - 0.4) < 0.0001)
    #expect(abs(s.frames(in: space)[2]!.maxX - space.view.maxX) <= 1)
    s.setShare(0.75)
    #expect(s.filledShares == [0.75, 1.0 / 3])
    // Going to the other window changes nothing; giving it a width does.
    s.setShare(0.3)
    let before = s.filledShares
    s.setFocus(2)
    #expect(s.filledShares == before)
    s.setShare(0.5)
    #expect(abs(s.filledShares[0] - 0.5) < 0.0001 && s.filledShares[1] == 0.5)
    // What a window was lent is not its width: a third one finds both at their own.
    s = strip([1, 2], share: 0.4)
    s.setShare(0.25)
    s.sync(present: [1, 2, 3], shares: [3: 0.5])
    #expect(s.shown.map(\.share).sorted() == [0.25, 0.4, 0.5])
}

@Test func closingAWindowClosesTheGapAndFocusesTheNeighbour() {
    var s = strip([1, 2, 3])
    s.setFocus(2)
    s.remove(2)
    #expect(s.shown.map(\.windows) == [[1], [3]])
    #expect(s.focus == 3)
}

@Test func aWindowThatGoesAwayComesBackToItsPlace() {
    var s = strip([1, 2, 3])
    s.setFocus(2)
    s.setShare(2.0 / 3)
    s.sync(present: [1, 3])
    #expect(s.windows == [1, 3])
    s.sync(present: [3, 1, 2])
    #expect(s.windows == [1, 2, 3])
    #expect(s.shown[1].share == 2.0 / 3)
    s.sync(present: [1, 3], existing: [1, 3])
    #expect(!s.contains(2))
}

@Test func widthsCycleAndFullComesBack() {
    var s = strip([1, 2])
    s.cycleShare()
    #expect(s.shown[0].share == 2.0 / 3)
    s.cycleShare()
    #expect(s.shown[0].share == 1)
    s.cycleShare()
    #expect(s.shown[0].share == 1.0 / 3)
    s.cycleShare(by: -1)
    #expect(s.shown[0].share == 1)
    s.setShare(0.4)
    s.toggleFull()
    #expect(s.shown[0].share == 1)
    s.toggleFull()
    #expect(s.shown[0].share == 0.4)
}

@Test func stackingSplitsTheHeightAndUnstackingUndoesIt() {
    var s = strip([1, 2, 3])
    s.setFocus(2)
    let done4 = s.stack()
    #expect(done4)
    #expect(s.shown.map(\.windows) == [[1, 2], [3]])
    let frames = s.frames(in: space)
    #expect(frames[1]!.minX == frames[2]!.minX)
    #expect(frames[1]!.maxY + Tiler.gap == frames[2]!.minY)
    #expect(abs(frames[2]!.maxY - space.view.maxY) <= 1)
    let done5 = s.focusWindow(by: -1)
    #expect(done5 && s.focus == 1)
    let done6 = s.focusWindow(by: -1)
    #expect(!done6)
    s.setFocus(2)
    let done7 = s.unstack()
    #expect(done7)
    #expect(s.shown.map(\.windows) == [[1], [2], [3]])
    let done8 = s.unstack()
    #expect(!done8)
}

@Test func theFirstColumnStacksToTheRight() {
    var s = strip([1, 2])
    let done9 = s.stack()
    #expect(done9)
    #expect(s.shown.map(\.windows) == [[2, 1]])
    let done10 = s.stack()
    #expect(!done10)
}

@Test func tabsShareOneFrameUnderTheBar() {
    var s = strip([1, 2, 3])
    s.setFocus(2)
    s.stack()
    let done11 = s.toggleTabs()
    #expect(done11)
    let frames = s.frames(in: space)
    #expect(frames[1] == frames[2])
    let bar = s.tabBars(in: space)[0]
    #expect(bar.windows == [1, 2] && bar.active == 2)
    #expect(bar.frame.maxY <= frames[1]!.minY)
    let done12 = s.focusWindow(by: 1)
    #expect(done12 && s.focus == 1)
}

@Test func aTallWindowTakesHeightFromItsNeighbours() {
    let heights = ScrollStrip.heights([600, 0, 0], total: 900, gap: 12)
    #expect(heights[0] == 600)
    #expect(heights[1] == heights[2])
    #expect(heights.reduce(0, +) + 24 <= 900)
}

@Test func minimumWidthsAreRespected() {
    var tight = space
    tight.minimums = [1: CGSize(width: 960, height: 640)]
    var s = strip([1, 2])
    s.setShare(1.0 / 3)
    #expect(s.frames(in: tight)[1]!.width == 960)
}

@Test func everyPictureFillsOnePageWithoutOverlap() {
    for pattern in ScrollStrip.Pattern.allCases where pattern != .chain {
        let count = pattern.columns.reduce(0, +)
        var s = strip((1...UInt32(count)).map { $0 }, share: 0.75)
        s.apply(pattern, in: space)
        let frames = Array(s.frames(in: space).values)
        #expect(frames.count == count)
        #expect(Tiler.isClean(frames, in: area), "\(pattern)")
        #expect(s.columnsInView(in: space).count == pattern.columns.count)
    }
}

@Test func picturesRepeatPastTheEdgeAndTurnToTheFocusedPage() {
    var s = strip([1, 2, 3, 4, 5, 6])
    s.setFocus(5)
    s.apply(.four, in: space)
    #expect(s.shown.map(\.windows) == [[1, 2], [3, 4], [5, 6]])
    #expect(s.focus == 5)
    #expect(abs(s.frames(in: space)[5]!.maxX - space.view.maxX) <= 1)
}

@Test func theChainBringsTheOldWidthsBack() {
    var s = strip([1, 2, 3])
    s.setShare(0.75)
    s.apply(.six, in: space)
    s.apply(.four, in: space)
    s.apply(.chain, in: space)
    #expect(s.shown.map(\.windows) == [[1], [2], [3]])
    #expect(s.shown.map(\.share) == [0.75, 0.5, 0.5])
}

@Test func adoptingKeepsATidyDeskAsItIs() {
    let split = Tiler.splitFrames(in: area, count: 3)!
    var s = ScrollStrip()
    s.adopt([(1, split[0]), (2, split[1]), (3, split[2])], in: space, tidy: false)
    s.reveal(in: space)
    #expect(s.shown.map(\.windows) == [[1], [2, 3]])
    let frames = s.frames(in: space)
    #expect(abs(frames[1]!.width - split[0].width) <= 2)
    #expect(abs(frames[3]!.maxY - split[2].maxY) <= 2)
}

@Test func swipesLandOnAColumnAndMoveTheFocus() {
    var s = strip([1, 2, 3, 4, 5])
    s.offset = s.dragged(to: 700, in: space)
    s.land(velocity: 0, in: space)
    #expect(s.columnsInView(in: space) == [1, 2])
    #expect(s.focus == 2)
    s.offset = s.dragged(to: 90_000, in: space)
    s.land(velocity: 4000, in: space)
    #expect(s.columnsInView(in: space) == [3, 4])
    #expect(s.dragged(to: -400, in: space) == -100)
}

@Test func draggingAWindowReordersOrStacks() {
    var s = strip([1, 2, 3], share: 1.0 / 3)
    let two = s.frames(in: space)[2]!, three = s.frames(in: space)[3]!
    let high = space.view.minY + 40, low = space.view.maxY - 40
    #expect(s.drop(1, at: CGPoint(x: two.minX + 10, y: high), in: space) == .before(2))
    #expect(s.drop(1, at: CGPoint(x: two.midX, y: high), in: space) == .above(2))
    #expect(s.drop(1, at: CGPoint(x: two.midX, y: low), in: space) == .below(2))
    #expect(s.drop(1, at: CGPoint(x: three.maxX - 10, y: high), in: space) == .after(3))
    let shape = s.shape
    s.place(1, .before(2), in: space)
    #expect(s.shape == shape)
    s.place(1, .after(3), in: space)
    #expect(s.windows == [2, 3, 1])
    s.place(1, .below(2), in: space)
    #expect(s.shown.map(\.windows) == [[2, 1], [3]])
    s.place(1, .above(2), in: space)
    #expect(s.shown.map(\.windows) == [[1, 2], [3]])
    s.place(1, .after(2), in: space)
    #expect(s.shown.map(\.windows) == [[2], [1], [3]])
}

/// Wherever a dragged window is let go, its place is on the display, on the side of its
/// neighbour that the pointer is on.
@Test func everyPointOfTheDisplayHasAPlace() {
    for shares in [[1, 1], [0.5, 1], [1, 0.5], [0.93, 1, 1], [0.5, 0.5, 0.5], [1.0 / 3, 1.0 / 3, 1.0 / 3], [0.25, 0.75, 1]] as [[Double]] {
        for focus in shares.indices {
            for guest in [false, true] {
                var s = ScrollStrip()
                let ids = shares.indices.map { UInt32($0 + 1) }
                s.sync(present: ids, shares: Dictionary(uniqueKeysWithValues: zip(ids, shares)))
                s.setFocus(ids[focus])
                s.reveal(in: space)
                for id in guest ? [9] : s.columnsInView(in: space).map({ s.shown[$0].windows[0] }) {
                    for x in [area.minX, area.maxX - 1] + stride(from: space.view.minX, through: space.view.maxX, by: 40) {
                        for y in stride(from: space.view.minY, through: space.view.maxY, by: 60) {
                            for moved in [-200, 0, 200] as [CGFloat] {
                                var after = s
                                let drop = s.drop(id, at: CGPoint(x: x, y: y), moved: moved, in: space)
                                after.place(id, drop, share: 1, in: space)
                                let frames = after.frames(in: space)
                                let frame = frames[id]!
                                #expect(frame.minX >= space.view.minX - 1 && frame.maxX <= space.view.maxX + 1 && frame.width > 200)
                                #expect(Set(after.windows) == Set(ids + [id]))
                                switch drop {
                                case .before(let other): #expect(frame.maxX < frames[other]!.minX && frames[other]!.maxX <= space.view.maxX + 1)
                                case .after(let other): #expect(frame.minX > frames[other]!.maxX && frames[other]!.minX >= space.view.minX - 1)
                                case .above(let other): #expect(frame.maxY < frames[other]!.minY)
                                case .below(let other): #expect(frame.minY > frames[other]!.maxY)
                                case .stay: #expect(!guest)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Test func twoWideWindowsLetGoSideBySideShareTheDisplay() {
    var s = strip([1, 2], share: 1)
    // Window 1 fills the display; the sides and the bottom of its own place bring 2 in.
    let mid = space.view.midY
    #expect(s.drop(1, at: CGPoint(x: space.view.minX + 60, y: mid), moved: 0, in: space) == .stay)
    #expect(s.drop(1, at: CGPoint(x: space.view.minX + 60, y: mid), moved: -300, in: space) == .before(2))
    #expect(s.drop(1, at: CGPoint(x: space.view.maxX - 60, y: mid), moved: 300, in: space) == .after(2))
    #expect(s.drop(1, at: CGPoint(x: area.maxX - 1, y: mid), moved: 300, in: space) == .after(2))
    #expect(s.drop(1, at: CGPoint(x: space.view.midX, y: space.view.maxY - 60), in: space) == .below(2))
    var second = s
    second.setFocus(2)
    second.reveal(in: space)
    #expect(second.drop(2, at: CGPoint(x: area.minX, y: mid), moved: -300, in: space) == .before(1))
    s.place(1, .after(2), in: space)
    let frames = s.frames(in: space)
    #expect(s.windows == [2, 1])
    #expect(abs(frames[2]!.minX - space.view.minX) <= 1 && abs(frames[1]!.maxX - space.view.maxX) <= 2)
    #expect(abs(frames[1]!.width - frames[2]!.width) <= 2)
    // A narrow one keeps its width.
    var narrow = ScrollStrip()
    narrow.sync(present: [1, 2], shares: [1: 0.25, 2: 1])
    narrow.place(1, .after(2), in: space)
    #expect(narrow.shown.map(\.share) == [0.75, 0.25])
    // Windows that need more than the display together keep their widths and scroll.
    var needy = space
    needy.minimums = [1: CGSize(width: 900, height: 200), 2: CGSize(width: 900, height: 200)]
    var big = strip([1, 2], share: 1)
    big.place(1, .after(2), in: needy)
    #expect(big.shown.map(\.share) == [1, 1])
}

@Test func windowsPastTheEdgeStayOnTheirOwnDisplay() {
    let right = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    var closed = space
    closed.rightClosed = true
    let peeking = CGRect(x: 1300, y: 42, width: 700, height: 876)
    #expect(ScrollStrip.resting(peeking, area: area, space: space, otherScreens: []) == peeking.origin)
    let parked = CGRect(origin: ScrollStrip.resting(peeking, area: area, space: closed, otherScreens: [right]), size: peeking.size)
    #expect(!parked.intersects(right))
    #expect(parked.intersects(area))
    let gone = ScrollStrip.resting(peeking.offsetBy(dx: 900, dy: 0), area: area, space: space, otherScreens: [])
    #expect(gone.x == area.maxX - 1 && gone.y == area.maxY - 1)
}

@Test func aClosedSideStartsAtAColumn() {
    var closed = space
    closed.leftClosed = true
    var s = strip([1, 2, 3], share: 0.75)
    s.setFocus(2)
    s.reveal(in: closed)
    #expect(s.frames(in: closed)[2]!.minX == closed.view.minX)
}

@Test func windowsWaitAtAClosedEdgeWhileMoving() {
    var closed = space
    closed.leftClosed = true
    let leaving = CGRect(x: area.minX - 200, y: 42, width: 700, height: 876)
    let waiting = ScrollStrip.resting(leaving, area: area, space: closed, otherScreens: [], moving: true)
    #expect(waiting.x == closed.view.minX && waiting.y == 42)
    let settled = ScrollStrip.resting(leaving, area: area, space: closed, otherScreens: [])
    #expect(settled.x == area.maxX - 1)
}

/// With Stage Manager on, macOS pulls back a window showing less than a good part of
/// it. Asking for that place in the first place keeps it from jumping.
@Test func stageManagerKeepsPartOfAWindowInView() {
    let sliver = CGRect(x: area.maxX - 200, y: 42, width: 700, height: 876)
    #expect(ScrollStrip.resting(sliver, area: area, space: space, otherScreens: []) == sliver.origin)
    #expect(ScrollStrip.resting(sliver, area: area, space: space, otherScreens: [], keeps: 350, moving: true) == sliver.origin)
    let parked = ScrollStrip.resting(sliver, area: area, space: space, otherScreens: [], keeps: 350)
    #expect(parked == CGPoint(x: area.maxX - 350, y: area.maxY - 1))
    let enough = sliver.offsetBy(dx: -200, dy: 0)
    #expect(ScrollStrip.resting(enough, area: area, space: space, otherScreens: [], keeps: 350) == enough.origin)
}

@Test func aShortTurnOfTheWheelGoesOneColumnOn() {
    var s = strip([1, 2, 3, 4, 5])
    let column = s.frames(in: space)[2]!.minX - s.frames(in: space)[1]!.minX
    // A quarter of a column: without a lean it goes back, with one it goes on.
    var back = s
    back.offset = column * 0.25
    back.land(velocity: 0, in: space)
    #expect(back.offset == 0)
    s.offset = column * 0.25
    s.land(velocity: 0, lean: 1, in: space)
    #expect(s.columnsInView(in: space) == [1, 2])
    // Just past a column, it settles there instead of skipping to the next.
    s.offset += column * 0.05
    s.land(velocity: 0, lean: 1, in: space)
    #expect(s.columnsInView(in: space) == [1, 2])
    #expect(s.withinReach(-90_000, in: space) == -space.view.width * 0.3)
}

@Test func windowsOpenAtTheWidthTheirAppHad() {
    let space = ScrollStrip.Space(area: CGRect(x: 0, y: 0, width: 1600, height: 1000))
    var strip = ScrollStrip()
    strip.sync(present: [1, 2], newShare: 0.5, shares: [2: 0.4])
    #expect(strip.shown.map(\.share) == [0.5, 0.4])
    // Once on the strip, its own width wins.
    strip.sync(present: [1, 2], newShare: 0.5, shares: [1: 0.9])
    #expect(strip.shown.map(\.share) == [0.5, 0.4])

    var fresh = ScrollStrip()
    fresh.adopt([(1, CGRect(x: 0, y: 0, width: 800, height: 900)), (2, CGRect(x: 820, y: 0, width: 780, height: 900))],
                in: space, tidy: true, shares: [2: 0.42])
    #expect(fresh.shown.map(\.share) == [0.5, 0.42])

    // A stack's width belongs to all of it.
    var stack = ScrollStrip()
    stack.adopt([(1, CGRect(x: 0, y: 0, width: 800, height: 490)), (2, CGRect(x: 0, y: 500, width: 800, height: 490))],
                in: space, tidy: true, shares: [1: 0.67])
    #expect(stack.shown.map(\.windows) == [[1, 2]])
    #expect(stack.shown.map(\.share) == [0.5])
}

@Test func closingTheWindowInUseKeepsYourPlace() {
    // As the app reports it: the window is gone from the desk and from the system.
    var s = strip([1, 2, 3, 4])
    s.setFocus(3)
    s.sync(present: [1, 2, 4], existing: [1, 2, 4])
    #expect(s.focus == 4)
    s.sync(present: [1, 2], existing: [1, 2])
    #expect(s.focus == 2)
    // Minimized: still open, no longer on the desk.
    s = strip([1, 2, 3, 4])
    s.setFocus(2)
    s.sync(present: [1, 3, 4])
    #expect(s.focus == 3)
    s.sync(present: [], existing: [])
    #expect(s.focus == nil && s.isEmpty)
}

@Test func aWindowThatReplacesTheOneInUseTakesItsPlace() {
    var s = strip([1, 2, 3])
    s.setFocus(2)
    s.sync(present: [1, 3, 9], existing: [1, 3, 9])
    #expect(s.windows == [1, 9, 3])
    s.setFocus(3)
    s.sync(present: [1, 9, 10], existing: [1, 9, 10])
    #expect(s.windows == [1, 9, 10])
    // Closing one of a stack leaves the column, so a new window opens beside it.
    s = strip([1, 2, 3])
    s.setFocus(2)
    _ = s.stack()
    s.sync(present: [1, 3, 9], existing: [1, 3, 9])
    #expect(s.shown.map(\.windows) == [[1], [9], [3]])
}

@Test func widthsAreRememberedDisplayByDisplay() {
    var widths = ColumnWidths()
    #expect(widths.share(of: "notes", on: "laptop", full: 1668) == nil)
    widths.note(0.93, of: "notes", on: "laptop", full: 1668)
    #expect(widths.share(of: "notes", on: "laptop", full: 1668) == 0.93)
    // The same window on an ultrawide keeps its points, not its share of the display.
    let wide = widths.share(of: "notes", on: "ultrawide", full: 3428)!
    #expect(abs(wide * 3428 - 0.93 * 1668) < 0.03 * 3428)
    widths.note(0.75, of: "notes", on: "ultrawide", full: 3428)
    #expect(widths.share(of: "notes", on: "laptop", full: 1668) == 0.93)
    // Wider than the display there is: it fills it.
    #expect(widths.share(of: "notes", on: "small", full: 1200) == 1)
    widths.note(.nan, of: "mail", on: "laptop", full: 1668)
    #expect(widths.share(of: "mail", on: "laptop", full: 1668) == nil)
}

@Test func aDraggedIconMovesItsColumn() {
    var s = strip([1, 2, 3, 4])
    s.setFocus(1)
    // The last one to the middle, and the window in use stays in use.
    var moved = s.moveColumn(of: 4, to: 1)
    #expect(moved)
    #expect(s.windows == [1, 4, 2, 3] && s.focus == 1)
    moved = s.moveColumn(of: 1, to: 3)
    #expect(moved)
    #expect(s.windows == [4, 2, 3, 1] && s.focus == 1)
    for (id, place) in [(1, 3), (1, 4), (9, 0)] as [(UInt32, Int)] {
        moved = s.moveColumn(of: id, to: place)
        #expect(!moved)
    }
    // A minimized window between them keeps its place.
    s = strip([1, 2, 3, 4])
    s.sync(present: [1, 3, 4])
    moved = s.moveColumn(of: 4, to: 0)
    #expect(moved)
    #expect(s.shown.flatMap(\.windows) == [4, 1, 3])
    s.sync(present: [1, 2, 3, 4])
    #expect(s.windows == [4, 1, 2, 3])
}

@Test func aDraggedIconTakesAPlaceOnceItCoversHalfANeighbour() {
    let others: [CGFloat] = [36, 36, 36]
    #expect(ScrollStrip.place(at: 0, among: others, gap: 4) == 0)
    #expect(ScrollStrip.place(at: 17, among: others, gap: 4) == 0)
    #expect(ScrollStrip.place(at: 19, among: others, gap: 4) == 1)
    #expect(ScrollStrip.place(at: 80, among: others, gap: 4) == 2)
    #expect(ScrollStrip.place(at: 120, among: others, gap: 4) == 3)
    #expect(ScrollStrip.place(at: 50, among: [], gap: 4) == 0)
}
