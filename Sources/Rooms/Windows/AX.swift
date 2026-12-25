import AppKit
import ApplicationServices

/// Thin helpers over the Accessibility API. Everything runs on the main actor:
/// AXUIElement isn't Sendable, and every call is a short IPC round-trip.
@MainActor
enum AX {
    static var hasGlobalAccess: Bool { AXIsProcessTrusted() }
    private static var scopedAccess = false
    static var isTrusted: Bool { hasGlobalAccess || scopedAccess }

    static var permissionLocation: String {
        if #available(macOS 27.3, *) {
            return L("Privacidade e Segurança → Ignorar Proteção do Sistema e dos Apps", "Privacy & Security → System & App Protection Override")
        }
        return L("Privacidade e Segurança → Acessibilidade", "Privacy & Security → Accessibility")
    }

    static func refreshTrust() {
        guard #available(macOS 27.3, *), !hasGlobalAccess else { return }
        scopedAccess = NSWorkspace.shared.runningApplications.contains { running in
            running.activationPolicy == .regular && running != .current &&
            windowList(app(running.processIdentifier)) != nil
        }
    }

    /// Windows don't inherit the short wait `app(_:)` sets: without this, one hung app
    /// could hold Plano for the 6 seconds macOS allows by default.
    static func limitWaits() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1) }

    static func windowList(_ app: AXUIElement) -> [AXUIElement]? {
        attribute(app, kAXWindowsAttribute)
    }

    /// Shows the system prompt that leads to Privacy & Security › Accessibility.
    static func requestTrust() {
        guard !hasGlobalAccess else { return }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func app(_ pid: pid_t) -> AXUIElement {
        let el = AXUIElementCreateApplication(pid)
        // A hung app must never freeze Rooms (the default timeout is ~6 s).
        AXUIElementSetMessagingTimeout(el, 0.5)
        return el
    }

    static func attribute<T>(_ el: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func elements(_ el: AXUIElement, _ name: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success,
              let array = value as? [AnyObject] else { return [] }
        return array.map { $0 as! AXUIElement }
    }

    static func frame(_ el: AXUIElement) -> CGRect? {
        var pos = CGPoint.zero, size = CGSize.zero
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s,
              AXValueGetValue(p as! AXValue, .cgPoint, &pos),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    static func canTile(_ el: AXUIElement) -> Bool {
        var movable = DarwinBoolean(false), resizable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(el, kAXPositionAttribute as CFString, &movable) == .success && movable.boolValue
            && AXUIElementIsAttributeSettable(el, kAXSizeAttribute as CFString, &resizable) == .success && resizable.boolValue
    }

    /// Sets a window's frame in as few visible steps as possible. Each change makes the
    /// app lay itself out again, so: only the position when the size is already right;
    /// position first when growing (the bigger window then fits where it lands), size
    /// first when shrinking. macOS clamps size to the display a window is on, so a
    /// size that didn't take (a move to another display) is set once more at the end.
    static func setFrame(_ el: AXUIElement, _ r: CGRect) {
        guard let current = frame(el) else {
            setSize(el, r.size); setPosition(el, r.origin); setSize(el, r.size)
            return
        }
        let sameSize = abs(current.width - r.width) < 1 && abs(current.height - r.height) < 1
        if sameSize {
            setPosition(el, r.origin)
            return
        }
        if r.width >= current.width && r.height >= current.height {
            setPosition(el, r.origin)
            setSize(el, r.size)
        } else {
            setSize(el, r.size)
            setPosition(el, r.origin)
        }
        if let after = frame(el), abs(after.width - r.width) > 1 || abs(after.height - r.height) > 1 {
            setSize(el, r.size)
        }
    }

    static func setPosition(_ el: AXUIElement, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v) }
    }

    static func setSize(_ el: AXUIElement, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v) }
    }

    static func setBool(_ el: AXUIElement, _ name: String, _ value: Bool) {
        AXUIElementSetAttributeValue(el, name as CFString, (value ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }

    static func raise(_ el: AXUIElement) {
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    /// The window-server ID for an AX window, via the private `_AXUIElementGetWindow`
    /// that every macOS window manager uses. Looked up at runtime so a future macOS
    /// without it degrades to title matching instead of crashing.
    static func windowID(_ el: AXUIElement) -> CGWindowID? {
        guard let getWindow = getWindowFunction else { return nil }
        var id: CGWindowID = 0
        return getWindow(el, &id) == .success && id != 0 ? id : nil
    }

    private typealias GetWindowFunction = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let getWindowFunction: GetWindowFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindowFunction.self)
    }()
}
