import ApplicationServices
import Foundation

/// Moves many windows at once for animations. Every app gets its own queue, so one
/// that answers slowly falls behind alone, and only the latest position of a window
/// is ever sent: steps an app had no time for are skipped, not piled up.
final class WindowMover: @unchecked Sendable {
    struct Window: @unchecked Sendable {
        let id: CGWindowID
        let pid: pid_t
        let element: AXUIElement
    }

    private struct Step {
        var window: Window
        var origin: CGPoint
        var size: CGSize?
        /// Last step: check the size took, and report the real frame.
        var settle: (@Sendable (CGRect?) -> Void)?
    }

    // Everything below is guarded by `lock`; the Accessibility calls run outside it.
    private let lock = NSLock()
    private var steps: [CGWindowID: Step] = [:]
    private var busy: Set<CGWindowID> = []
    private var queues: [pid_t: DispatchQueue] = [:]
    private var enhanced: Set<pid_t> = []

    func move(_ window: Window, to origin: CGPoint, size: CGSize? = nil, settle: (@Sendable (CGRect?) -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        // A size still waiting to be sent must not be lost to a later position.
        steps[window.id] = Step(window: window, origin: origin, size: size ?? steps[window.id]?.size, settle: settle)
        guard busy.insert(window.id).inserted else { return }
        queue(window.pid).async { [self] in drain(window.id) }
    }

    /// While an app runs with its "enhanced" interface on, it animates every move by
    /// itself and trails behind. It's switched off for the ride and back on afterwards,
    /// except for `keepOff` apps, where that costs seconds.
    func begin(_ pids: Set<pid_t>) {
        for pid in pids {
            lock.lock()
            let queue = queue(pid)
            lock.unlock()
            queue.async { [self] in
                let app = Self.app(pid)
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &value) == .success,
                      value as? Bool == true else { return }
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
                lock.lock(); enhanced.insert(pid); lock.unlock()
            }
        }
    }

    func end(keepOff: Set<pid_t>) {
        lock.lock()
        let back = enhanced.subtracting(keepOff)
        enhanced = []
        let targets = back.map { ($0, queue($0)) }
        lock.unlock()
        for (pid, queue) in targets {
            queue.async { AXUIElementSetAttributeValue(Self.app(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        }
    }

    /// Drops what hasn't been sent and waits (briefly) for what has, so whoever moves
    /// windows next has the last word.
    func stop() {
        lock.lock()
        steps = [:]
        let running = Array(queues.values)
        lock.unlock()
        let group = DispatchGroup()
        for queue in running { queue.async(group: group) {} }
        _ = group.wait(timeout: .now() + 0.6)
    }

    /// Call with `lock` held.
    private func queue(_ pid: pid_t) -> DispatchQueue {
        if let queue = queues[pid] { return queue }
        let queue = DispatchQueue(label: "plano.mover.\(pid)", qos: .userInteractive)
        queues[pid] = queue
        return queue
    }

    private func drain(_ id: CGWindowID) {
        while true {
            lock.lock()
            guard let step = steps.removeValue(forKey: id) else {
                busy.remove(id)
                lock.unlock()
                return
            }
            lock.unlock()
            let element = step.window.element
            if let size = step.size { Self.set(size, on: element) }
            Self.set(step.origin, on: element)
            guard let settle = step.settle else { continue }
            var frame = Self.frame(element)
            // Some apps refuse a size while they are still being moved.
            if let size = step.size, let now = frame, abs(now.width - size.width) > 1 || abs(now.height - size.height) > 1 {
                Self.set(size, on: element)
                Self.set(step.origin, on: element)
                usleep(60_000)
                frame = Self.frame(element)
            }
            settle(frame)
        }
    }

    // MARK: Accessibility, off the main thread

    private static func app(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return app
    }

    private static func set(_ point: CGPoint, on element: AXUIElement) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) }
    }

    private static func set(_ size: CGSize, on element: AXUIElement) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) }
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
}
