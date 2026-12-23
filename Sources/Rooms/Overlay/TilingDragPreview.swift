import AppKit
import RoomsCore

/// Draws the proposed tiles without taking focus or intercepting the mouse.
@MainActor
final class TilingDragPreview {
    struct Tile: Equatable {
        let id: CGWindowID
        let frame: CGRect
        let appName: String
        let dragged: Bool
    }

    private var tiles: [Tile] = []
    private var panels: [NSPanel] = []

    func show(_ tiles: [Tile]) {
        guard tiles != self.tiles else { return }
        self.tiles = tiles
        while panels.count < tiles.count { panels.append(makePanel()) }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for (panel, tile) in zip(panels, tiles) {
            let frame = Geometry.axRect(fromCocoa: tile.frame, primaryHeight: primaryHeight)
            let view = panel.contentView as? TileView
            view?.tile = tile
            panel.setFrame(frame, display: true)
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        for panel in panels.dropFirst(tiles.count) { panel.orderOut(nil) }
    }

    func hide() { show([]) }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.identifier = NSUserInterfaceItemIdentifier("Plano.TilingDragPreview")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle, .stationary]
        panel.animationBehavior = .none
        panel.contentView = TileView()
        return panel
    }

    private final class TileView: NSView {
        var tile: Tile? { didSet { needsDisplay = true } }

        override func draw(_ dirtyRect: NSRect) {
            guard let tile else { return }
            let raised = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 14, yRadius: 14)
            let accent = tile.dragged ? StatusIcon.violet : NSColor.controlAccentColor
            accent.withAlphaComponent(tile.dragged ? 0.26 : 0.13).setFill()
            raised.fill()
            NSColor.white.withAlphaComponent(0.78).setStroke()
            raised.lineWidth = 4
            raised.stroke()
            accent.setStroke()
            raised.lineWidth = 2
            raised.stroke()

            let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let text = NSAttributedString(string: tile.appName, attributes: [.font: font, .foregroundColor: NSColor.white])
            let size = text.size()
            guard size.width + 36 < bounds.width, size.height + 32 < bounds.height else { return }
            let badge = CGRect(x: 14, y: bounds.maxY - size.height - 25, width: size.width + 16, height: size.height + 10)
            NSColor.black.withAlphaComponent(0.77).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 7, yRadius: 7).fill()
            text.draw(at: CGPoint(x: badge.minX + 8, y: badge.minY + 5))
        }
    }
}
