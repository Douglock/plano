import Foundation

/// Turns the uneven steps of a mouse's side wheel into one smooth ride: what the wheel
/// asked for is paid out frame by frame, and the ride ends a moment after the last step.
public struct WheelRide: Sendable {
    /// How long the wheel rests before the strip lands.
    public static let rest: TimeInterval = 0.18
    /// Time to cover about two thirds of what's left.
    static let ease: TimeInterval = 0.035

    private var pending: Double = 0
    private var lastTurn: TimeInterval
    private var lastFrame: TimeInterval
    /// Which way the wheel last went: -1, 0 or 1.
    public private(set) var direction: Double = 0

    public init(at now: TimeInterval) {
        lastTurn = now
        lastFrame = now
    }

    public mutating func turn(_ points: Double, at now: TimeInterval) {
        guard points != 0 else { return }
        // Turning back answers at once instead of finishing the old way first.
        if pending * points < 0 { pending = 0 }
        pending += points
        direction = points > 0 ? 1 : -1
        lastTurn = now
    }

    /// Points to move in this frame, and whether the ride is over.
    public mutating func frame(at now: TimeInterval) -> (move: Double, finished: Bool) {
        let passed = max(0, now - lastFrame)
        lastFrame = now
        var move = pending * (1 - exp(-passed / Self.ease))
        if abs(pending - move) < 0.5 { move = pending }
        pending -= move
        return (move, pending == 0 && now - lastTurn >= Self.rest)
    }
}
