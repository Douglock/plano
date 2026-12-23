import AppKit
import RoomsCore

/// The layout pictures and the widths, right in Plano's menu: point at one to read
/// what it does, click to do it.
@MainActor
final class StripMenuView: NSView {
    private struct Choice {
        let command: StripCommand
        let rect: NSRect
        /// Panes to draw, in the unit square with y up.
        let panes: [(rect: CGRect, isOn: Bool)]
    }

    private var choices: [Choice] = []
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }
    private let onChoose: (StripCommand) -> Void
    private let share: Double?
    private static let width: CGFloat = 288
    private let margin: CGFloat = 14

    init(share: Double?, onChoose: @escaping (StripCommand) -> Void) {
        self.share = share
        self.onChoose = onChoose
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 214))
        build()
        setAccessibilityLabel(L("Desenhos e larguras da faixa", "Strip pictures and widths"))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        let room = Self.width - margin * 2
        let cell = NSSize(width: (room - 3 * 8) / 4, height: 42)
        for (i, pattern) in ScrollStrip.Pattern.allCases.enumerated() {
            let rect = NSRect(x: margin + CGFloat(i % 4) * (cell.width + 8), y: 148 - CGFloat(i / 4) * (cell.height + 8), width: cell.width, height: cell.height)
            choices.append(Choice(command: .layout(pattern), rect: rect, panes: Self.panes(pattern)))
        }
        let shares = ScrollStrip.shares
        let small = (room - CGFloat(shares.count - 1) * 6) / CGFloat(shares.count)
        for (i, share) in shares.enumerated() {
            let rect = NSRect(x: margin + CGFloat(i) * (small + 6), y: 28, width: small, height: 28)
            let panes: [(CGRect, Bool)] = share > 0.99 ? [(CGRect(x: 0, y: 0, width: 1, height: 1), true)]
                : [(CGRect(x: 0, y: 0, width: share, height: 1), true), (CGRect(x: share, y: 0, width: 1 - share, height: 1), false)]
            choices.append(Choice(command: .share(share), rect: rect, panes: panes))
        }
    }

    private static func panes(_ pattern: ScrollStrip.Pattern) -> [(rect: CGRect, isOn: Bool)] {
        if pattern == .chain {
            // The strip running past the edge.
            return [(CGRect(x: -0.2, y: 0, width: 0.4, height: 1), false), (CGRect(x: 0.2, y: 0, width: 0.6, height: 1), true),
                    (CGRect(x: 0.8, y: 0, width: 0.4, height: 1), false)]
        }
        let width = 1 / CGFloat(pattern.columns.count)
        return pattern.columns.enumerated().flatMap { c, count in
            (0..<count).map { row in
                (CGRect(x: CGFloat(c) * width, y: CGFloat(row) / CGFloat(count), width: width, height: 1 / CGFloat(count)), true)
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hovered = index(event) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    private func index(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return choices.firstIndex { $0.rect.insetBy(dx: -3, dy: -3).contains(point) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let i = index(event) else { return }
        let command = choices[i].command
        enclosingMenuItem?.menu?.cancelTracking()
        // Once the menu has gone, so the window you were in has its focus back.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80)) { [onChoose] in onChoose(command) }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, choice) in choices.enumerated() {
            let isCurrent: Bool = if case .share(let s) = choice.command, let share { abs(s - share) < 0.01 } else { false }
            let isHovered = hovered == i
            let shape = NSBezierPath(roundedRect: choice.rect, xRadius: 7, yRadius: 7)
            NSColor.labelColor.withAlphaComponent(isHovered ? 0.13 : 0.06).setFill()
            shape.fill()
            if isCurrent { NSColor.controlAccentColor.setStroke(); shape.lineWidth = 1.5; shape.stroke() }
            let inner = choice.rect.insetBy(dx: 6, dy: 6)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: inner).addClip()
            for pane in choice.panes {
                let rect = NSRect(x: inner.minX + pane.rect.minX * inner.width, y: inner.minY + pane.rect.minY * inner.height,
                                  width: pane.rect.width * inner.width, height: pane.rect.height * inner.height).insetBy(dx: 1, dy: 1)
                (pane.isOn ? (isHovered ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.72))
                           : NSColor.labelColor.withAlphaComponent(0.2)).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        func text(_ string: String, at y: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) {
            NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: weight), .foregroundColor: color])
                .draw(at: NSPoint(x: margin, y: y))
        }
        text(L("Desenhos", "Pictures"), at: 195, color: .secondaryLabelColor, weight: .semibold)
        text(L("Largura da coluna", "Column width"), at: 62, color: .secondaryLabelColor, weight: .semibold)
        if let hovered { text(choices[hovered].command.title, at: 7, color: .labelColor) }
        else { text(L("Aponte para um desenho para ver o que ele faz", "Point at a picture to see what it does"), at: 7, color: .tertiaryLabelColor) }
    }
}
