import CoreGraphics
import Foundation
import Testing
@testable import RoomsCore

// MARK: Parking never lands on another display

private let laptop = CGRect(x: 0, y: 0, width: 1728, height: 1117)
private let window = CGSize(width: 1000, height: 700)

private func spill(_ origin: CGPoint, onto others: [CGRect]) -> CGFloat {
    let parked = CGRect(origin: origin, size: window)
    return others.reduce(0) { s, o in let x = o.intersection(parked); return s + (x.isNull ? 0 : x.width * x.height) }
}

@Test func parkingAvoidsAMonitorInAnyDirection() {
    let monitors = [
        CGRect(x: -823, y: -1418, width: 3360, height: 1418),   // above (this desk)
        CGRect(x: 1728, y: 0, width: 2560, height: 1440),       // right
        CGRect(x: 0, y: 1117, width: 2560, height: 1440),       // below
        CGRect(x: -2560, y: 0, width: 2560, height: 1440),      // left
    ]
    for monitor in monitors {
        let origin = Geometry.parkingOrigin(windowSize: window, screen: laptop, otherScreens: [monitor])
        #expect(spill(origin, onto: [monitor]) == 0, "\(monitor)")
        // A sliver stays on the laptop, so macOS keeps the window.
        #expect(laptop.intersects(CGRect(origin: origin, size: window)), "\(monitor)")
    }
}

@Test func parkingPicksTheLeastBadCornerWhenBoxedIn() {
    let around = [CGRect(x: 1728, y: -2000, width: 3000, height: 5000), CGRect(x: -3000, y: -2000, width: 3000, height: 5000)]
    let origin = Geometry.parkingOrigin(windowSize: window, screen: laptop, otherScreens: around)
    #expect(laptop.intersects(CGRect(origin: origin, size: window)))
}

// MARK: Ways back stay on a connected display

@Test func aWayBackToAMissingDisplayComesToAConnectedOne() {
    let fromGoneMonitor = CGRect(x: 500, y: -1200, width: 2000, height: 900)
    let back = Geometry.keptOnScreen(fromGoneMonitor, screens: [laptop])
    #expect(laptop.contains(back))
    let onLaptop = CGRect(x: 100, y: 100, width: 800, height: 600)
    #expect(Geometry.keptOnScreen(onLaptop, screens: [laptop]) == onLaptop)
}

// MARK: Clean layouts

@Test func cleanMeansInsideAndNotOverlapping() {
    let a = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    #expect(Tiler.isClean([CGRect(x: 0, y: 0, width: 500, height: 1000), CGRect(x: 500, y: 0, width: 500, height: 1000)], in: a))
    #expect(!Tiler.isClean([CGRect(x: 0, y: 0, width: 600, height: 1000), CGRect(x: 500, y: 0, width: 500, height: 1000)], in: a))
    #expect(!Tiler.isClean([CGRect(x: 600, y: 0, width: 500, height: 1000)], in: a))
}

// MARK: Browser windows: a free one first

@Test func aClosedBrowserWindowIsReplacedByAFreeOneFirst() {
    let slot = WindowSlot(bundleID: "chrome", title: "Project A", windowID: 1, frame: FractionalFrame(x: 0, y: 0, w: 1, h: 1))
    let other = WindowInfo(bundleID: "chrome", title: "Project B", windowID: 20)   // another room's
    let free = WindowInfo(bundleID: "chrome", title: "New Tab", windowID: 30)
    #expect(SlotMatcher.assign(slots: [slot], windows: [other, free], claimed: [20]) == [0: 1])
    // With nothing free, any window of the app still fills it.
    #expect(SlotMatcher.assign(slots: [slot], windows: [other], claimed: [20]) == [0: 0])
}

// MARK: An unreadable ledger is kept aside, not lost

@Test func anUnreadableLedgerIsMovedAside() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appending(path: "resting.json")
    try Data("{ not json".utf8).write(to: url)
    #expect(RestLedger.load(from: url).entries.isEmpty)
    let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("resting.unreadable-") }
    #expect(kept.count == 1)
}

// MARK: No window squeezed to nothing

@Test func anUnknownMinimumIsNeverSqueezedToNothing() {
    // Teams, Granola (minimum not known yet) and WhatsApp (won't go below 970×600)
    // on a laptop with the Dock showing: any layout offered gives Granola a usable
    // size, never the 0-wide Focus that made Tab look broken.
    let laptop = CGRect(x: 0, y: 33, width: 1728, height: 1000)
    let mins = [CGSize(width: 360, height: 360), .zero, CGSize(width: 970, height: 600)]
    for kind in [LayoutKind.focus, .columns, .grid] where Tiler.fits(count: 3, kind: kind, in: laptop, mins: mins) {
        let f = Tiler.frames(count: 3, kind: kind, in: laptop, mins: mins)
        #expect(f[1].width >= Tiler.usable.width - 1 && f[1].height >= Tiler.usable.height - 1, "\(kind): Granola \(f[1])")
    }
    // With Granola measured (500×400) it's the same: the trio needs 1,862 pt across
    // or 1,016 pt of height, and the laptop has 1,696 × 968.
    let measured = [CGSize(width: 360, height: 360), CGSize(width: 500, height: 400), CGSize(width: 970, height: 600)]
    #expect(Tiler.autoKind(count: 3, in: laptop, mins: measured) == .stack)
}

@Test func tidyLayoutsGiveEveryWindowAUsableSize() {
    let laptop = CGRect(x: 0, y: 33, width: 1728, height: 1000)
    for n in 2...8 {
        for kind in [LayoutKind.focus, .columns, .grid] where Tiler.fits(count: n, kind: kind, in: laptop) {
            for r in Tiler.frames(count: n, kind: kind, in: laptop) {
                #expect(r.width >= Tiler.usable.width - 1 && r.height >= Tiler.usable.height - 1, "\(kind) \(n)")
            }
        }
    }
}

// MARK: A sliver of a window isn't a place to return to

@Test func aSliverSlidesBackIntoItsDisplay() {
    let main = CGRect(x: 0, y: 0, width: 3440, height: 1440)
    // What an app reopened past the edge of the strip had: 60 points in view.
    let sliver = CGRect(x: -1506, y: 42, width: 1566, height: 1307)
    #expect(Geometry.keptOnScreen(sliver, screens: [main]) == CGRect(x: 0, y: 42, width: 1566, height: 1307))
    #expect(Geometry.keptOnScreen(CGRect(x: 100, y: 1430, width: 800, height: 600), screens: [main]).maxY == 1440)
    // Half out on purpose stays where it is, and so does a window across two displays.
    let half = CGRect(x: -700, y: 42, width: 1400, height: 900)
    #expect(Geometry.keptOnScreen(half, screens: [main]) == half)
    let across = CGRect(x: 3380, y: 42, width: 160, height: 900)
    #expect(Geometry.keptOnScreen(across, screens: [main, CGRect(x: 3440, y: 0, width: 1512, height: 982)]) == across)

    // Where "too little" starts: 120 points across, 40 down, or half of a small window.
    func kept(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPoint {
        Geometry.keptOnScreen(CGRect(x: x, y: y, width: w, height: h), screens: [main]).origin
    }
    #expect(kept(3320, 100, 800, 600) == CGPoint(x: 3320, y: 100))
    #expect(kept(3321, 100, 800, 600) == CGPoint(x: 2640, y: 100))
    #expect(kept(100, 1400, 800, 600) == CGPoint(x: 100, y: 1400))
    #expect(kept(100, 1401, 800, 600) == CGPoint(x: 100, y: 840))
    #expect(kept(-100, 100, 200, 300) == CGPoint(x: -100, y: 100))
    #expect(kept(-101, 100, 200, 300) == CGPoint(x: 0, y: 100))
    // A title bar above every display can't be grabbed.
    #expect(kept(200, -800, 1200, 900) == CGPoint(x: 200, y: 0))
    // Undo puts back what was there, slivers too.
    #expect(Geometry.keptOnScreen(sliver, screens: [main], minimum: 0) == sliver)
    // Opened on a running strip: at least half must show.
    let third = CGRect(x: 2900, y: 42, width: 1566, height: 900)
    #expect(Geometry.keptOnScreen(third, screens: [main]) == third)
    #expect(Geometry.keptOnScreen(third, screens: [main], minimum: .infinity).maxX == 3440)
    // Displays one above the other show the same width, not twice as much.
    let stacked = [CGRect(x: 0, y: -1440, width: 2560, height: 1440), CGRect(x: 0, y: 0, width: 2560, height: 1440)]
    #expect(Geometry.keptOnScreen(CGRect(x: -1430, y: -600, width: 1500, height: 1200), screens: stacked).minX == 0)
}

@Test func versionsCompareByNumber() {
    #expect(Version.isNewer("0.10.0", than: "0.9.1"))
    #expect(Version.isNewer("1.0", than: "0.9.9"))
    #expect(!Version.isNewer("0.9.0", than: "0.9.0"))
    #expect(!Version.isNewer("0.9", than: "0.9.0"))
    #expect(!Version.isNewer("0.8.4", than: "0.9.0"))
}
