import CoreGraphics

/// Movements on their way from the thread that reads the trackpad to the one that moves
/// the windows. When windows are slow to move, steps add up to one, so the strip catches
/// up with the fingers instead of replaying every step late.
public struct GestureQueue: Sendable {
    public enum Movement: Equatable, Sendable {
        case began(CGPoint)
        case moved(CGFloat)
        case ended(CGFloat, lean: CGFloat)
        case stepped(CGPoint, Int)
    }

    private var waiting: [Movement] = []

    public init() {}

    /// True when nothing was waiting: time to call the other side.
    public mutating func add(_ movement: Movement) -> Bool {
        if case .moved(let more) = movement, case .moved(let delta) = waiting.last {
            waiting[waiting.count - 1] = .moved(delta + more)
            return false
        }
        waiting.append(movement)
        return waiting.count == 1
    }

    public mutating func take() -> [Movement] {
        defer { waiting = [] }
        return waiting
    }
}
