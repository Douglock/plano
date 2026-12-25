import CoreGraphics

/// The width each app's windows were last given on the strip, display by display. Half
/// of a laptop's screen and half of an ultrawide are very different windows.
public struct ColumnWidths: Codable, Equatable, Sendable {
    private struct Width: Codable, Equatable, Sendable {
        var share: Double
        var points: Double
    }

    /// By app, then by display.
    private var apps: [String: [String: Width]] = [:]
    /// The display each app was last sized on.
    private var last: [String: String] = [:]

    public init() {}

    /// The share an app opens at. On a display where it was never sized, it keeps the
    /// width in points it has on the other one, as far as that fits.
    /// - Parameter full: the width of a column that fills the display.
    public func share(of app: String, on display: String, full: CGFloat) -> Double? {
        let share: Double
        if let own = apps[app]?[display] {
            share = own.share
        } else if let other = last[app].flatMap({ apps[app]?[$0] }), full > 0 {
            let same = other.points / Double(full)
            share = ScrollStrip.shares.first { abs($0 - same) < 0.03 } ?? same
        } else {
            return nil
        }
        return share.isFinite ? min(1, max(0.1, share)) : nil
    }

    public mutating func note(_ share: Double, of app: String, on display: String, full: CGFloat) {
        guard share.isFinite, full > 0 else { return }
        apps[app, default: [:]][display] = Width(share: share, points: share * Double(full))
        last[app] = display
    }
}
