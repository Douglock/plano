import AppKit

/// The running apps that have windows and a Dock icon. macOS answers "is this a regular
/// app?" with a round-trip per process, and a Mac runs a hundred or more, so the
/// answer is kept until an app opens or closes instead of asked on every look at the desk.
@MainActor
enum RegularApps {
    private static var known: [NSRunningApplication] = []
    private static var readAt: TimeInterval?
    /// For a moment after an app opens, ask every time: others may be opening with it.
    private static var openingUntil: TimeInterval = 0
    private static var watching = false

    /// Without Plano itself.
    static func all() -> [NSRunningApplication] {
        watch()
        let now = ProcessInfo.processInfo.systemUptime
        // An app can gain or lose its Dock icon while running, and macOS doesn't tell.
        let front = NSWorkspace.shared.frontmostApplication
        let frontIsNew = front.map { $0 != .current && !known.contains($0) && $0.activationPolicy == .regular } ?? false
        if frontIsNew || now < openingUntil || readAt.map({ now - $0 > 10 }) ?? true {
            known = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }
            readAt = now
        }
        #if DEBUG
        // Development builds can keep to one app and leave the other windows alone.
        if let only = UserDefaults.standard.string(forKey: "stripOnly") { return known.filter { !$0.isTerminated && $0.bundleIdentifier == only } }
        #endif
        return known.filter { !$0.isTerminated && $0.activationPolicy == .regular }
    }

    private static func watch() {
        guard !watching else { return }
        watching = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            // Delivered on the posting (main) thread, before anyone acts on the change.
            _ = center.addObserver(forName: name, object: nil, queue: nil) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let pid = app?.processIdentifier
                MainActor.assumeIsolated {
                    if name == NSWorkspace.didActivateApplicationNotification, known.contains(where: { $0.processIdentifier == pid }) { return }
                    readAt = nil
                    if name == NSWorkspace.didLaunchApplicationNotification { openingUntil = ProcessInfo.processInfo.systemUptime + 5 }
                }
            }
        }
    }
}
