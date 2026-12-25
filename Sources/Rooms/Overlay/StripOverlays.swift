import AppKit
import RoomsCore

/// The tab bar above a column whose windows are shown one at a time.
@MainActor
final class StripTabs {
    struct Tab: Equatable {
        let id: CGWindowID
        let title: String
        let icon: NSImage?
        let isActive: Bool
        static func == (a: Tab, b: Tab) -> Bool { a.id == b.id && a.title == b.title && a.isActive == b.isActive }
    }

    struct Bar {
        /// Accessibility coordinates.
        let frame: CGRect
        let tabs: [Tab]
    }

    private var panels: [NSPanel] = []

    func show(_ bars: [Bar], onChoose: @escaping (CGWindowID) -> Void) {
        while panels.count < bars.count { panels.append(makePanel()) }
        let height = NSScreen.screens.first?.frame.height ?? 0
        for (panel, bar) in zip(panels, bars) {
            let frame = Geometry.axRect(fromCocoa: bar.frame, primaryHeight: height)
            if panel.frame.size == frame.size { panel.setFrameOrigin(frame.origin) } else { panel.setFrame(frame, display: true) }
            guard let view = panel.contentView as? BarView else { continue }
            view.onChoose = onChoose
            if view.tabs != bar.tabs { view.tabs = bar.tabs }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        for panel in panels.dropFirst(bars.count) where panel.isVisible { panel.orderOut(nil) }
    }

    func hide() { for panel in panels { panel.orderOut(nil) } }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = BarView()
        return panel
    }

    private final class BarView: NSView {
        var tabs: [Tab] = [] { didSet { needsDisplay = true; setAccessibilityLabel(tabs.map(\.title).joined(separator: ", ")) } }
        var onChoose: (CGWindowID) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func rect(_ index: Int) -> NSRect {
            let width = bounds.width / CGFloat(max(1, tabs.count))
            return NSRect(x: width * CGFloat(index), y: 0, width: width, height: bounds.height)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let i = tabs.indices.first(where: { rect($0).contains(point) }) { onChoose(tabs[i].id) }
        }

        override func draw(_ dirtyRect: NSRect) {
            let radius: CGFloat = 9
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            for (i, tab) in tabs.enumerated() {
                let cell = rect(i).insetBy(dx: 3, dy: 3)
                if tab.isActive {
                    NSColor.controlAccentColor.withAlphaComponent(0.24).setFill()
                    NSBezierPath(roundedRect: cell, xRadius: radius - 3, yRadius: radius - 3).fill()
                }
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                let text = NSAttributedString(string: tab.title, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: tab.isActive ? .semibold : .regular),
                    .foregroundColor: tab.isActive ? NSColor.labelColor : NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ])
                let icon: CGFloat = 15
                let room = max(0, cell.width - icon - 22)
                let width = min(ceil(text.size().width), room)
                let x = cell.midX - (icon + 6 + width) / 2
                tab.icon?.draw(in: NSRect(x: x, y: cell.midY - icon / 2, width: icon, height: icon))
                let height = ceil(text.size().height)
                text.draw(with: NSRect(x: x + icon + 6, y: cell.midY - height / 2, width: width, height: height),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
        }
    }
}

/// Where you are on the strip: one mark per column, the ones in view brighter, the
/// focused one ringed. Appears while moving and fades by itself; click a mark to go
/// to that window. It stays as long as the pointer is on it, and names the window
/// under the pointer: two windows of one app share an icon.
@MainActor
final class StripPill {
    struct Item {
        let windows: [CGWindowID]
        let icons: [NSImage]
        let isFocused: Bool
        let isInView: Bool
    }

    private var panel: NSPanel?
    private var fade: DispatchWorkItem?
    private var showing = 0

    private let label = StripLabel()

    func show(_ items: [Item], on area: CGRect, titleOf: @escaping (CGWindowID) -> String, onChoose: @escaping (CGWindowID) -> Void) {
        let panel = panel ?? makePanel()
        self.panel = panel
        guard let view = panel.contentView as? PillView else { return }
        view.items = items
        // The marks may have moved under a pointer that didn't.
        label.hide()
        view.onChoose = onChoose
        view.onPoint = { [weak self, weak view] window, mark in
            guard let self, let window, let view, let home = view.window else { self?.label.hide(); return }
            label.show(titleOf(window), above: home.convertToScreen(view.convert(mark, to: nil)))
        }
        view.onHover = { [weak self] inside in if inside { self?.stay() } else { self?.fadeOut(after: 0.7) } }
        let size = view.fittingSize
        let height = NSScreen.screens.first?.frame.height ?? 0
        let place = CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 22, width: size.width, height: size.height)
        panel.setFrame(Geometry.axRect(fromCocoa: place, primaryHeight: height), display: true)
        stay()
        panel.orderFrontRegardless()
        // Long enough to reach it with the pointer.
        if !panel.frame.contains(NSEvent.mouseLocation) { fadeOut(after: 2) }
    }

    /// Back to full strength, even halfway through fading.
    private func stay() {
        showing += 1
        fade?.cancel()
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0; panel.animator().alphaValue = 1 }
        panel.alphaValue = 1
    }

    private func fadeOut(after delay: TimeInterval) {
        fade?.cancel()
        let now = showing
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel, showing == now else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 },
                                                 completionHandler: { MainActor.assumeIsolated {
                                                     if self.showing == now { panel.orderOut(nil); self.label.hide() }
                                                 } })
        }
        fade = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hide() {
        showing += 1
        fade?.cancel()
        label.hide()
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle, .stationary]
        panel.contentView = PillView()
        return panel
    }

    private final class PillView: NSView {
        var items: [Item] = [] { didSet { needsDisplay = true; pointed = nil } }
        /// The window under the pointer and its mark, in the view's coordinates.
        var onPoint: (CGWindowID?, NSRect) -> Void = { _, _ in }
        private var pointed: CGWindowID?
        var onChoose: (CGWindowID) -> Void = { _ in }
        var onHover: (Bool) -> Void = { _ in }
        private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }
        private let icon: CGFloat = 22, step: CGFloat = 12, pad: CGFloat = 7, gap: CGFloat = 4

        private func width(_ item: Item) -> CGFloat { icon + step * CGFloat(max(0, item.icons.count - 1)) + pad * 2 }

        override var fittingSize: NSSize {
            NSSize(width: items.map(width).reduce(0, +) + gap * CGFloat(max(0, items.count - 1)) + 16, height: icon + pad * 2 + 16)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { onHover(true); mouseMoved(with: event) }
        override func mouseExited(with event: NSEvent) { hovered = nil; pointed = nil; onPoint(nil, .zero); onHover(false) }

        override func mouseMoved(with event: NSEvent) {
            let hit = hit(event)
            hovered = hit?.item
            guard hit?.window != pointed else { return }
            pointed = hit?.window
            onPoint(hit?.window, hit.map { mark($0.item) } ?? .zero)
        }

        private func mark(_ index: Int) -> NSRect {
            let before = items.prefix(index).map { width($0) + gap }.reduce(0, +)
            return NSRect(x: 8 + before, y: 8, width: width(items[index]), height: icon + pad * 2)
        }

        override func mouseDown(with event: NSEvent) { if let hit = hit(event) { onChoose(hit.window) } }

        /// The mark under the pointer and, in a stack, the window whose icon it is on.
        private func hit(_ event: NSEvent) -> (item: Int, window: CGWindowID)? {
            let point = convert(event.locationInWindow, from: nil)
            var x: CGFloat = 8
            for (i, item) in items.enumerated() {
                let width = width(item)
                if point.x >= x - gap / 2, point.x < x + width + gap / 2, bounds.contains(point), !item.windows.isEmpty {
                    let n = Int((point.x - x - pad) / step)
                    return (i, item.windows[min(max(0, n), item.windows.count - 1)])
                }
                x += width + gap
            }
            return nil
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.withAlphaComponent(0.94).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).fill()
            for (index, item) in items.enumerated() {
                let cell = mark(index)
                let shape = NSBezierPath(roundedRect: cell.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
                let lit = index == hovered
                if item.isInView || lit { NSColor.labelColor.withAlphaComponent(lit ? 0.18 : 0.08).setFill(); shape.fill() }
                if item.isFocused { NSColor.controlAccentColor.setStroke(); shape.lineWidth = 2; shape.stroke() }
                for (i, image) in item.icons.enumerated() {
                    image.draw(in: NSRect(x: cell.minX + pad + step * CGFloat(i), y: cell.midY - icon / 2, width: icon, height: icon),
                               from: .zero, operation: .sourceOver, fraction: item.isInView || item.isFocused || lit ? 1 : 0.45)
                }
            }
        }
    }
}

/// The name of the window under the pointer, just above its mark.
@MainActor
private final class StripLabel {
    private var panel: NSPanel?
    private let text = NSTextField(labelWithString: "")

    /// `mark` in screen coordinates.
    func show(_ title: String, above mark: NSRect) {
        guard !title.isEmpty else { hide(); return }
        let panel = panel ?? makePanel()
        self.panel = panel
        text.stringValue = title
        let size = NSSize(width: min(420, ceil(text.intrinsicContentSize.width) + 24), height: 28)
        var frame = NSRect(x: mark.midX - size.width / 2, y: mark.maxY + 14, width: size.width, height: size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(mark) })?.visibleFrame {
            frame.origin.x = min(max(frame.minX, screen.minX + 8), screen.maxX - size.width - 8)
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Never between the pointer and the marks.
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle, .stationary]
        panel.animationBehavior = .none
        let card = NSBox()
        card.boxType = .custom
        card.titlePosition = .noTitle
        card.borderWidth = 0
        card.cornerRadius = 9
        // Asked again on every drawing, so it follows light and dark with the text.
        card.fillColor = NSColor(name: nil) { _ in NSColor.windowBackgroundColor.withAlphaComponent(0.96) }
        card.contentViewMargins = .zero
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.lineBreakMode = .byTruncatingMiddle
        text.alignment = .center
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.translatesAutoresizingMaskIntoConstraints = false
        card.contentView?.addSubview(text)
        if let inside = card.contentView {
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: inside.leadingAnchor, constant: 12),
                text.trailingAnchor.constraint(equalTo: inside.trailingAnchor, constant: -12),
                text.centerYAnchor.constraint(equalTo: inside.centerYAnchor),
            ])
        }
        panel.contentView = card
        return panel
    }
}
