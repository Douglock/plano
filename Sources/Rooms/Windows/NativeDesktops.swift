import AppKit
import Darwin
import RoomsCore

/// Moves only complete groups of an app's windows when the system offers a
/// process-level move. Window and desktop membership are checked after the call.
@MainActor
enum NativeDesktops {
    struct Target {
        let display: String
        let id: UInt64
    }

    struct Transfer {
        var blocked = Set<CGWindowID>()
        var didMove = false
        var apps = Set<String>()
        var bundles = Set<String>()
    }

    private typealias Connect = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyMembership = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias Assign = @convention(c) (Int32, pid_t, UInt64) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func resolve<T>(_ name: String, as type: T.Type) -> T? {
        guard let library, let pointer = dlsym(library, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let connection = resolve("SLSMainConnectionID", as: Connect.self)?() ?? 0
    private static let copyDisplays = resolve("SLSCopyManagedDisplaySpaces", as: CopyDisplays.self)
    private static let copyMembership = resolve("SLSCopySpacesForWindows", as: CopyMembership.self)
    private static let assign = resolve("SLSProcessAssignToSpace", as: Assign.self)

    private static func displays() -> [[String: Any]] {
        copyDisplays?(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
    }

    static func current(on display: String) -> Target? {
        let rows = displays()
        let row = rows.first { ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(display) == .orderedSame }
            ?? (rows.count == 1 ? rows.first : nil)
        guard let active = row?["Current Space"] as? [String: Any],
              (active["type"] as? NSNumber)?.intValue == 0,
              let id = (active["id64"] as? NSNumber)?.uint64Value, id != 0 else { return nil }
        return Target(display: display, id: id)
    }

    private static func membership(_ id: CGWindowID) -> Set<UInt64> {
        let result = copyMembership?(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return Set(result?.map(\.uint64Value) ?? [])
    }

    static func bring(_ slots: [WindowSlot], to target: Target) async -> Transfer {
        var transfer = Transfer()
        guard copyMembership != nil, current(on: target.display)?.id == target.id,
              let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return transfer }
        let desktops = Set(displays().flatMap { ($0["Spaces"] as? [[String: Any]]) ?? [] }.compactMap { row -> UInt64? in
            guard (row["type"] as? NSNumber)?.intValue == 0 else { return nil }
            return (row["id64"] as? NSNumber)?.uint64Value
        })
        let byPID = Dictionary(grouping: rows.filter {
            ($0[kCGWindowLayer as String] as? Int) == 0
        }, by: { $0[kCGWindowOwnerPID as String] as? pid_t ?? 0 })
        let groups = Dictionary(grouping: slots, by: \.bundleID)
        var requested: [CGWindowID: (name: String, bundle: String)] = [:]

        for (bundle, saved) in groups {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
                guard app != .current else { continue }
                let appRows = byPID[app.processIdentifier] ?? []
                let appIDs = Set(appRows.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
                let selected = Set(saved.compactMap(\.windowID)).intersection(appIDs)
                let remote = selected.filter { id in
                    let spaces = membership(id)
                    return !spaces.isEmpty && !spaces.contains(target.id)
                }
                guard !remote.isEmpty else { continue }
                transfer.blocked.formUnion(remote)
                let name = app.localizedName ?? saved.first?.app ?? bundle
                // A process-level move must never gather windows from other work.
                guard appIDs.subtracting(selected).allSatisfy({ membership($0) == [target.id] }),
                      remote.allSatisfy({ let spaces = membership($0); return spaces.count == 1 && spaces.isSubset(of: desktops) }),
                      let assign, current(on: target.display)?.id == target.id,
                      assign(connection, app.processIdentifier, target.id) == 0 else {
                    transfer.apps.insert(name)
                    transfer.bundles.insert(bundle)
                    continue
                }
                for id in remote { requested[id] = (name, bundle) }
            }
        }

        for _ in 0..<9 where !requested.isEmpty {
            for id in requested.keys.filter({ membership($0).contains(target.id) }) {
                requested[id] = nil
                transfer.blocked.remove(id)
                transfer.didMove = true
            }
            if !requested.isEmpty { try? await Task.sleep(for: .milliseconds(42)) }
        }
        transfer.apps.formUnion(requested.values.map(\.name))
        transfer.bundles.formUnion(requested.values.map(\.bundle))
        return transfer
    }
}
