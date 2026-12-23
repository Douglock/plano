import AppKit
import RoomsCore

/// A miniature, drawn from the same window frames the click will apply.
final class DesktopLayoutPreview: NSView {
    private var layout: WindowEngine.DesktopLayout?
    private var message = L("Passe o mouse para ver a prévia", "Hover to preview")

    func show(_ layout: WindowEngine.DesktopLayout?, message: String?) {
        self.layout = layout
        self.message = message ?? L("Passe o mouse para ver a prévia", "Hover to preview")
        setAccessibilityLabel(layout.map { L("Prévia de ", "Preview of ") + title(for: $0.kind) } ?? self.message)
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 288, height: 132) }
    override var isFlipped: Bool { true }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Passe o mouse para ver a prévia", "Hover to preview"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.stroke()

        guard let layout else {
            let text = NSAttributedString(string: message, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return
        }
        let available = bounds.insetBy(dx: 8, dy: 8)
        let area = layout.screen.visible
        let scale = min(available.width / area.width, available.height / area.height)
        let monitor = CGRect(x: available.midX - area.width * scale / 2,
                             y: available.midY - area.height * scale / 2,
                             width: area.width * scale, height: area.height * scale)
        let outline = NSBezierPath(roundedRect: monitor, xRadius: 7, yRadius: 7)
        NSColor.windowBackgroundColor.setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()

        for (index, placement) in layout.placements.enumerated() {
            let target = placement.frame
            let tile = CGRect(x: monitor.minX + (target.minX - area.minX) * scale,
                              y: monitor.minY + (target.minY - area.minY) * scale,
                              width: target.width * scale, height: target.height * scale)
            let path = NSBezierPath(roundedRect: tile, xRadius: 4, yRadius: 4)
            let color = index == 0 ? StatusIcon.violet : NSColor.secondaryLabelColor
            color.withAlphaComponent(index == 0 ? 0.19 : 0.10).setFill()
            path.fill()
            color.withAlphaComponent(0.65).setStroke()
            path.stroke()
            let side = min(24, tile.width - 6, tile.height - 6)
            if side >= 12, let image = placement.window.app.icon {
                image.draw(in: CGRect(x: tile.midX - side / 2, y: tile.midY - side / 2, width: side, height: side),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }

    private func title(for kind: LayoutKind) -> String {
        switch kind {
        case .focus: layout?.placements.count == 1 ? L("Maximizar", "Maximize") : L("Principal à esquerda", "Main on the left")
        case .columns: L("Colunas", "Columns")
        case .rows: kind.localizedTitle
        case .grid: L("Grade", "Grid")
        default: "layout"
        }
    }
}

final class DesktopLayoutButton: NSButton {
    var onHover: (Bool) -> Void = { _ in }
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}

/// A window of the desk as its app icon: lit when it takes part in the layout,
/// dimmed when it's left out. The small number is its ⌥ key.
final class WindowChip: NSButton {
    init(icon: NSImage?, number: Int?, title: String, selected: Bool, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        image = icon
        imagePosition = .imageAbove
        imageScaling = .scaleProportionallyDown
        attributedTitle = NSAttributedString(string: number.map(String.init) ?? " ", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = selected ? NSColor.labelColor.withAlphaComponent(0.10).cgColor : NSColor.clear.cgColor
        alphaValue = selected ? 1 : 0.38
        toolTip = title
        setAccessibilityLabel(title)
        setAccessibilityValue(selected ? L("Incluída", "Included") : L("Fora do layout", "Left out"))
        widthAnchor.constraint(equalToConstant: 42).isActive = true
        heightAnchor.constraint(equalToConstant: 48).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
