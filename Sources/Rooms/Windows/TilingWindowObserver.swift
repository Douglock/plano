import AppKit
import ApplicationServices

/// Window membership changes are rare compared with a polling timer. Observe
/// them where the app supports AX events and leave the window-server poll as a fallback.
@MainActor
final class TilingWindowObserver {
    private var observers: [pid_t: AXObserver] = [:]
    private var registered: [CGWindowID: LiveWindow] = [:]
    private var minimized = Set<CGWindowID>()
    private var retryAfter: [pid_t: TimeInterval] = [:]
    var onChange: () -> Void = {}
    /// Another window of an app took focus. Only watched when set before `update`.
    var onFocus: (() -> Void)?

    func update(apps: [NSRunningApplication], windows: [LiveWindow]) {
        let pids = Set(apps.map(\.processIdentifier))
        let visible = Set(windows.compactMap(\.windowID))
        for (id, window) in registered where (!visible.contains(id) && !minimized.contains(id)) || !pids.contains(window.app.processIdentifier) {
            unregister(window)
            registered[id] = nil
            minimized.remove(id)
        }
        observers = observers.filter { pids.contains($0.key) }
        retryAfter = retryAfter.filter { pids.contains($0.key) }
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let now = ProcessInfo.processInfo.systemUptime
        for pid in pids where observers[pid] == nil && now >= retryAfter[pid, default: 0] {
            retryAfter[pid] = now + 20
            var observer: AXObserver?
            let result = AXObserverCreate(pid, { _, element, notification, context in
                guard let context else { return }
                // The observer source is installed only on the main run loop.
                MainActor.assumeIsolated {
                    Unmanaged<TilingWindowObserver>.fromOpaque(context).takeUnretainedValue()
                        .receive(element, notification: notification as String)
                }
            }, &observer)
            guard result == .success, let observer else { continue }
            let app = AX.app(pid)
            _ = AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString, pointer)
            if onFocus != nil { _ = AXObserverAddNotification(observer, app, kAXFocusedWindowChangedNotification as CFString, pointer) }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            observers[pid] = observer
        }
        for window in windows {
            guard let id = window.windowID, let observer = observers[window.app.processIdentifier] else { continue }
            if let previous = registered[id] {
                if CFEqual(previous.element, window.element) { continue }
                unregister(previous)
            }
            for notification in Self.windowEvents {
                _ = AXObserverAddNotification(observer, window.element, notification as CFString, pointer)
            }
            registered[id] = window
        }
    }

    func reset() {
        registered.removeAll()
        observers.removeAll()
        retryAfter.removeAll()
        minimized.removeAll()
        onChange = {}
        onFocus = nil
    }

    private func receive(_ element: AXUIElement, notification: String) {
        if notification == kAXFocusedWindowChangedNotification {
            onFocus?()
            return
        }
        if notification != kAXWindowCreatedNotification,
           let id = registered.first(where: { CFEqual($0.value.element, element) })?.key {
            if notification == kAXWindowMiniaturizedNotification {
                minimized.insert(id)
            } else {
                minimized.remove(id)
                if notification == kAXUIElementDestroyedNotification { registered[id] = nil }
            }
        }
        onChange()
    }

    private static let windowEvents = [
        kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    ]

    private func unregister(_ window: LiveWindow) {
        guard let observer = observers[window.app.processIdentifier], !window.app.isTerminated else { return }
        for notification in Self.windowEvents {
            _ = AXObserverRemoveNotification(observer, window.element, notification as CFString)
        }
    }
}
