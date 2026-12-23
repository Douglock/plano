import AppKit

/// Reads the state of macOS Stage Manager (Organizador Visual) so layouts can leave
/// its strip of recent apps uncovered.
@MainActor
enum StageManager {
    /// Preference key in Plano's own defaults. Absent means on.
    static let preferenceKey = "respectStageManager"

    enum Side { case left, right }

    struct Strip: Equatable {
        let side: Side
        /// Points to keep free, measured from the screen edge.
        let width: CGFloat
    }

    private static let domain = "com.apple.WindowManager" as CFString
    /// Added to the edge of the widest thumbnail. Layouts keep their own margin of
    /// 12 points inside the area, so a negative value brings windows close to the strip.
    private static let gap: CGFloat = -4
    private static var cache: (time: TimeInterval, thumbnails: [CGRect])?
    /// Last strip measured on each display. Kept while the thumbnails are away or
    /// growing under the pointer, so the usable area does not flicker.
    private static var measured: [String: Strip] = [:]

    static var respectsStrip: Bool {
        UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true
    }

    static var isOn: Bool {
        CFPreferencesAppSynchronize(domain)
        return flag("GloballyEnabled")
    }

    /// The same switch as in Control Center; macOS follows it right away. Only used to
    /// pause it for the scrolling strip, when you said so.
    static func setOn(_ on: Bool) {
        CFPreferencesSetAppValue("GloballyEnabled" as CFString, on as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
        cache = nil
    }

    /// Brings windows parked in the strip onto the current stage. macOS offers no call
    /// for this: Shift-clicking a thumbnail is how a window joins the stage you are on,
    /// so that is what this does, then puts the pointer back. Returns how many joined.
    static func gather(_ ids: Set<CGWindowID>) async -> Int {
        guard isOn, !ids.isEmpty else { return 0 }
        let home = CGEvent(source: nil)?.location
        var tried = Set<CGWindowID>()
        for _ in ids {
            guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] else { break }
            let parked = parkedWindows(in: rows).intersection(ids).subtracting(tried)
            var target: (id: CGWindowID, point: CGPoint)?
            for row in rows {
                guard let id = row[kCGWindowNumber as String] as? CGWindowID, parked.contains(id),
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
                // A strip pushed off the display by a window cannot be clicked.
                let point = CGPoint(x: rect.midX, y: rect.midY)
                var display = CGDirectDisplayID(), count: UInt32 = 0
                guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { continue }
                target = (id, point)
                break
            }
            guard let target else { break }
            tried.insert(target.id)
            let source = CGEventSource(stateID: .hidSystemState)
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                          mouseCursorPosition: target.point, mouseButton: .left) else { continue }
                event.flags = .maskShift
                event.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(25))
            }
            // Go on as soon as the window has left the strip (instead of a fixed wait),
            // then give the strip a moment to settle before the next click.
            let deadline = Date().addingTimeInterval(0.65)
            while Date() < deadline, parkedNow().contains(target.id) {
                try? await Task.sleep(for: .milliseconds(25))
            }
            await waitForStrip(ids.subtracting(tried), timeout: 0.35)
        }
        if !tried.isEmpty, let home { CGWarpMouseCursorPosition(home) }
        return tried.subtracting(parkedNow()).count
    }

    /// Parked windows and where their thumbnails are, right now.
    private static func parkedFrames() -> [CGWindowID: CGRect] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [:] }
        let parked = parkedWindows(in: rows)
        var frames: [CGWindowID: CGRect] = [:]
        for row in rows {
            guard let id = row[kCGWindowNumber as String] as? CGWindowID, parked.contains(id),
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            frames[id] = rect
        }
        return frames
    }

    private static func parkedNow() -> Set<CGWindowID> { Set(parkedFrames().keys) }

    /// Waits until the strip stops moving: the thumbnails of `ids` stay put for a
    /// moment (a click on a thumbnail still sliding into place misses), or nothing
    /// of `ids` is parked. Returns at `timeout` either way.
    static func waitForStrip(_ ids: Set<CGWindowID>, timeout: TimeInterval) async {
        guard !ids.isEmpty else { return }
        let deadline = Date().addingTimeInterval(timeout)
        var last: [CGWindowID: CGRect] = [:]
        var since = Date()
        while Date() < deadline {
            let now = parkedFrames().filter { ids.contains($0.key) }
            if now != last { last = now; since = Date() }
            else if Date().timeIntervalSince(since) >= (now.isEmpty ? 0.2 : 0.1) { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Stage Manager is on and set to keep the recent apps on screen.
    static var showsStrip: Bool {
        CFPreferencesAppSynchronize(domain)
        guard flag("GloballyEnabled") else { return false }
        return !flag("AutoHide")
    }

    /// The strip to keep free on a display, in Accessibility coordinates. Nil when
    /// Stage Manager is off, hides its strip, or the user turned the option off.
    static func strip(on screen: CGRect) -> Strip? {
        guard respectsStrip, showsStrip, screen.width > 0 else { return nil }
        let limit = (screen.width * 0.14).rounded()
        // Used until the thumbnails can be measured: a wide one takes about a tenth
        // of the display.
        let estimate = min(limit, max(140, (screen.width * 0.1).rounded()) + gap)
        let key = "\(screen)"
        let fallback = measured[key] ?? Strip(side: dockIsOnLeft ? .right : .left, width: estimate)
        let thumbnails = stripThumbnails().filter { $0.intersects(screen) }
        guard !thumbnails.isEmpty, !pointerIsOver(fallback, on: screen, reach: limit) else { return fallback }
        let centre = thumbnails.map(\.midX).reduce(0, +) / CGFloat(thumbnails.count)
        let strip: Strip
        if centre < screen.midX {
            let edge = thumbnails.map(\.maxX).max() ?? screen.minX
            strip = Strip(side: .left, width: min(limit, max(40, (edge - screen.minX + gap).rounded())))
        } else {
            let edge = thumbnails.map(\.minX).min() ?? screen.maxX
            strip = Strip(side: .right, width: min(limit, max(40, (screen.maxX - edge + gap).rounded())))
        }
        measured[key] = strip
        return strip
    }

    /// Thumbnails grow and slide while the pointer is over them.
    private static func pointerIsOver(_ strip: Strip, on screen: CGRect, reach: CGFloat) -> Bool {
        guard let point = CGEvent(source: nil)?.location, screen.contains(point) else { return false }
        return strip.side == .left ? point.x < screen.minX + reach : point.x > screen.maxX - reach
    }

    /// Visible area of a display without the strip.
    static func usable(visible: CGRect, screen: CGRect) -> CGRect {
        guard let strip = strip(on: screen) else { return visible }
        var area = visible
        switch strip.side {
        case .left:
            let minX = max(visible.minX, screen.minX + strip.width)
            area.origin.x = minX
            area.size.width = visible.maxX - minX
        case .right:
            area.size.width = min(visible.maxX, screen.maxX - strip.width) - visible.minX
        }
        // Never hand back an unusable area: a tiny display keeps its full width.
        return area.width >= visible.width * 0.6 ? area : visible
    }

    /// Windows parked in the strip. The window server lists them as on screen, at the
    /// place and size of their thumbnail, but they belong to another stage: they are
    /// not on the desk and must not be arranged with the windows that are.
    static func parkedWindows(in rows: [[String: Any]]) -> Set<CGWindowID> {
        var thumbnails: [CGRect] = []
        var windows: [(id: CGWindowID, rect: CGRect)] = []
        for row in rows {
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width < 420, rect.height < 420 else { continue }
            if row[kCGWindowOwnerName as String] as? String == "WindowManager" {
                thumbnails.append(rect)
            } else if let id = row[kCGWindowNumber as String] as? CGWindowID {
                windows.append((id, rect))
            }
        }
        guard !thumbnails.isEmpty else { return [] }
        return Set(windows.filter { window in
            thumbnails.contains { thumbnail in
                abs(thumbnail.minX - window.rect.minX) <= 1 && abs(thumbnail.minY - window.rect.minY) <= 1 &&
                abs(thumbnail.width - window.rect.width) <= 1 && abs(thumbnail.height - window.rect.height) <= 1
            }
        }.map(\.id))
    }

    private static func flag(_ key: String) -> Bool {
        (CFPreferencesCopyAppValue(key as CFString, domain) as? Bool) ?? false
    }

    private static var dockIsOnLeft: Bool {
        (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String) == "left"
    }

    /// Thumbnails of the recent apps, which macOS draws as small windows of its own.
    private static func stripThumbnails() -> [CGRect] {
        let now = ProcessInfo.processInfo.systemUptime
        if let cache, now - cache.time < 1 { return cache.thumbnails }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let thumbnails: [CGRect] = info.compactMap { window in
            guard window[kCGWindowOwnerName as String] as? String == "WindowManager",
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width < 420, rect.height < 420 else { return nil }
            return rect
        }
        cache = (now, thumbnails)
        return thumbnails
    }
}
