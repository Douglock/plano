import AppKit
import RoomsCore

/// Turns trackpad and wheel movement into strip scrolling: a mouse's side wheel or a
/// three- or four-finger swipe with no key held, and ⌥ with two fingers or any wheel.
/// Over a strip, macOS's own swipe with the same number of fingers is held back.
@MainActor
final class StripGestures {
    /// Whether there's a strip to move under this point (Accessibility coordinates).
    var canScroll: (CGPoint) -> Bool = { _ in false }
    var onBegin: (CGPoint) -> Void = { _ in }
    /// Points moved since the last call, positive to the right.
    var onMove: (CGFloat) -> Void = { _ in }
    /// Points per second when the fingers left, and which way a wheel leans (-1, 0, 1).
    var onEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
    var onStep: (CGPoint, Int) -> Void = { _, _ in }

    private var taps: [(port: CFMachPort, source: CFRunLoopSource)] = []
    private var fingers = 0
    private var sideWheel = false

    func start(fingers: Int, sideWheel: Bool) {
        stop()
        self.fingers = fingers
        self.sideWheel = sideWheel
        // One tap for all, so touches are counted before the swipe they turn into.
        var mask: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
        if fingers >= 3 { mask |= 1 << Self.gesture | 1 << Self.dockSwipe }
        add(mask: mask, options: .defaultTap)
    }

    func stop() {
        for tap in taps {
            CGEvent.tapEnable(tap: tap.port, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
            CFMachPortInvalidate(tap.port)
        }
        taps = []
        scroll = .idle
        touch = nil
        touching = 0
        holdsDockSwipe = false
        wheelTimer?.invalidate()
        wheelTimer = nil
        ride = nil
        driverSwipe = false
    }

    /// NSEvent.EventType.gesture: carries the touches.
    private static let gesture: UInt32 = 29
    /// What the Dock reads to change spaces and open Mission Control. Undocumented.
    private static let dockSwipe: UInt32 = 30

    private func add(mask: CGEventMask, options: CGEventTapOptions) {
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: options, eventsOfInterest: mask, callback: { _, type, event, me in
            guard let me else { return Unmanaged.passUnretained(event) }
            // The tap's source is on the main run loop.
            let swallow = MainActor.assumeIsolated {
                Unmanaged<StripGestures>.fromOpaque(me).takeUnretainedValue().received(type, event)
            }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            Log.file("Strip gestures: macOS refused the event tap")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        taps.append((port, source))
    }

    private func received(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout { Log.file("Strip gestures: macOS paused them, Plano was slow to answer") }
            // The end of a swipe may have gone by unseen: finish it, or the strip would wait for it.
            var moving = touch?.moving == true
            if case .moving = scroll { moving = true }
            scroll = .idle
            touch = nil
            holdsDockSwipe = false
            driverSwipe = false
            if moving { onEnd(0, 0) }
            for tap in taps { CGEvent.tapEnable(tap: tap.port, enable: true) }
            return false
        }
        if type == .scrollWheel { return scrolled(event) }
        if type.rawValue == Self.gesture { touched(event) }
        if type.rawValue == Self.dockSwipe { return holdsBack(event) }
        return false
    }

    // MARK: Speed

    private var samples: [(at: TimeInterval, delta: CGFloat)] = []

    private func sample(_ delta: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        samples.append((now, delta))
        samples.removeAll { now - $0.at > 0.09 }
    }

    /// Measured over the last moments, so one jumpy event doesn't fling the strip.
    private var velocity: CGFloat {
        let now = ProcessInfo.processInfo.systemUptime
        let recent = samples.filter { now - $0.at <= 0.09 }
        guard let first = recent.first, recent.count > 1 else { return 0 }
        return recent.map(\.delta).reduce(0, +) / CGFloat(max(0.016, now - first.at))
    }

    // MARK: ⌥ + scroll

    private enum Scroll { case idle, deciding(CGFloat, CGFloat), moving, coasting, other }
    private var scroll = Scroll.idle

    private func scrolled(_ event: CGEvent) -> Bool {
        guard let wheel = NSEvent(cgEvent: event) else { return false }
        let option = event.flags.intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]) == .maskAlternate
        let (x, y) = (wheel.scrollingDeltaX, wheel.scrollingDeltaY)
        let bare = event.flags.isDisjoint(with: [.maskAlternate, .maskCommand, .maskControl, .maskShift])
        // Mouse drivers with smooth scrolling (Logi Options+ does it) dress the side
        // wheel up as a trackpad swipe. A real trackpad has no program behind it.
        if event.getIntegerValueField(.eventSourceUnixProcessID) != 0, !wheel.phase.isEmpty {
            if wheel.phase.contains(.began) {
                driverSwipe = sideWheel && bare && abs(x) > abs(y) && (ride != nil || canScroll(event.location))
            }
            if driverSwipe {
                if x != 0 { turned(x * 3, at: event.location) }
                if wheel.phase.contains(.ended) || wheel.phase.contains(.cancelled) { driverSwipe = false }
                return true
            }
        }
        guard wheel.hasPreciseScrollingDeltas, !(wheel.phase.isEmpty && wheel.momentumPhase.isEmpty) else {
            if sideWheel, bare, abs(x) > abs(y), ride != nil || canScroll(event.location) {
                // Drivers with smooth scrolling count in points, plain wheels in lines.
                turned(x * (wheel.hasPreciseScrollingDeltas ? 3 : 60), at: event.location)
                return true
            }
            // With ⌥, one column per notch, whichever way it turns.
            guard option, canScroll(event.location) else { return false }
            let delta = x != 0 ? x : y
            if delta != 0 { onStep(event.location, delta > 0 ? -1 : 1) }
            return true
        }
        if !wheel.momentumPhase.isEmpty {
            // Our own landing takes the place of the system's coasting.
            if case .coasting = scroll {
                if wheel.momentumPhase.contains(.ended) || wheel.momentumPhase.contains(.cancelled) { scroll = .idle }
                return true
            }
            return false
        }
        if wheel.phase.contains(.mayBegin) { scroll = .idle; return false }
        if wheel.phase.contains(.began) {
            scroll = option && canScroll(event.location) ? .deciding(0, 0) : .other
            samples = []
        }
        switch scroll {
        case .deciding(let dx, let dy):
            if wheel.phase.contains(.ended) || wheel.phase.contains(.cancelled) { scroll = .idle; return true }
            let total = (dx + x, dy + y)
            guard abs(total.0) + abs(total.1) > 3 else { scroll = .deciding(total.0, total.1); return true }
            // Up and down with ⌥ belongs to the app (many zoom with it).
            guard abs(total.0) > abs(total.1) else { scroll = .other; return false }
            scroll = .moving
            onBegin(event.location)
            sample(total.0)
            onMove(total.0)
            return true
        case .moving:
            if wheel.phase.contains(.ended) || wheel.phase.contains(.cancelled) {
                scroll = .coasting
                onEnd(velocity, 0)
            } else if x != 0 {
                sample(x)
                onMove(x)
            }
            return true
        case .idle, .coasting, .other:
            return false
        }
    }

    // MARK: Side wheel

    private var ride: WheelRide?
    private var wheelTimer: Timer?
    /// A driver's make-believe swipe we took from its first event, and keep to its last.
    private var driverSwipe = false

    private func turned(_ points: CGFloat, at point: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if ride == nil {
            ride = WheelRide(at: now)
            onBegin(point)
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.wheelFrame() }
            }
            RunLoop.main.add(timer, forMode: .common)
            wheelTimer = timer
        }
        ride?.turn(points, at: now)
    }

    private func wheelFrame() {
        guard let (move, finished) = ride?.frame(at: ProcessInfo.processInfo.systemUptime) else { return }
        if move != 0 { onMove(move) }
        guard finished else { return }
        let lean = ride?.direction ?? 0
        wheelTimer?.invalidate()
        wheelTimer = nil
        ride = nil
        onEnd(0, lean)
    }

    // MARK: Bare fingers

    private var touching = 0
    private var holdsDockSwipe = false

    /// Whether to keep a sideways swipe from the Dock. Decided when it starts and kept
    /// to the end: the Dock must never see half of one.
    private func holdsBack(_ event: CGEvent) -> Bool {
        func field(_ number: UInt32) -> Int64 { CGEventField(rawValue: number).map { event.getIntegerValueField($0) } ?? 0 }
        guard field(110) == 23, field(123) == 1 else { return false }   // a Dock swipe, sideways
        let phase = NSEvent.Phase(rawValue: UInt(truncatingIfNeeded: field(132)))
        if phase.contains(.began) { holdsDockSwipe = touching == fingers && canScroll(event.location) }
        guard holdsDockSwipe else { return false }
        if phase.contains(.ended) || phase.contains(.cancelled) { holdsDockSwipe = false }
        return true
    }

    private var touch: (last: CGPoint, travelled: CGPoint, moving: Bool, at: CGPoint)?

    private func touched(_ event: CGEvent) {
        guard let gesture = NSEvent(cgEvent: event) else { return }
        let down = gesture.allTouches().filter { !$0.phase.isDisjoint(with: [.began, .moved, .stationary]) }
        touching = down.count
        guard down.count == fingers else {
            if touch?.moving == true {
                onEnd(velocity, 0)
            }
            touch = nil
            return
        }
        let n = CGFloat(down.count)
        let centre = CGPoint(x: down.map(\.normalizedPosition.x).reduce(0, +) / n, y: down.map(\.normalizedPosition.y).reduce(0, +) / n)
        guard var now = touch else {
            samples = []
            touch = (centre, .zero, false, event.location)
            return
        }
        let delta = CGPoint(x: centre.x - now.last.x, y: centre.y - now.last.y)
        now.last = centre
        now.travelled.x += delta.x
        now.travelled.y += delta.y
        // Resting fingers tremble: nothing moves until they clearly go sideways.
        if !now.moving, abs(now.travelled.x) > 0.025, abs(now.travelled.x) > abs(now.travelled.y) * 1.5, canScroll(now.at) {
            now.moving = true
            onBegin(now.at)
        }
        touch = now
        guard now.moving, delta.x != 0 else { return }
        // A full trackpad width moves the strip by about one and a half displays.
        let width = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }?.frame.width ?? 1500
        sample(delta.x * width * 1.5)
        onMove(delta.x * width * 1.5)
    }

    /// Whether macOS turns three fingers into a drag or a page swipe, which can't be
    /// held back.
    static func systemUses(fingers: Int) -> Bool {
        guard fingers == 3 else { return false }
        return ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].contains { domain in
            CFPreferencesCopyAppValue("TrackpadThreeFingerDrag" as CFString, domain as CFString) as? Bool == true
                || CFPreferencesCopyAppValue("TrackpadThreeFingerHorizSwipeGesture" as CFString, domain as CFString) as? Int == 1
        }
    }
}
