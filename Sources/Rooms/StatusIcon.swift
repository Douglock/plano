import AppKit

@MainActor
enum StatusIcon {
    static let violet = NSColor(srgbRed: 0.34, green: 0.25, blue: 0.68, alpha: 1)

    enum Pattern {
        case main, columns, rows, grid

        var panes: [CGRect] {
            switch self {
            case .main:
                return [CGRect(x: 1, y: 2, width: 9, height: 14),
                 CGRect(x: 12, y: 10, width: 5, height: 6),
                 CGRect(x: 12, y: 2, width: 5, height: 6)]
            case .columns:
                return (0..<3).map { CGRect(x: 1 + 6 * $0, y: 2, width: 4, height: 14) }
            case .rows:
                return [CGRect(x: 1, y: 10, width: 16, height: 6),
                        CGRect(x: 1, y: 2, width: 16, height: 6)]
            case .grid:
                return (0..<4).map { index in
                    let x = 1 + 9 * (index % 2)
                    let y = 2 + 8 * (index / 2)
                    return CGRect(x: x, y: y, width: 7, height: 6)
                }
            }
        }
    }

    static func doorway() -> NSImage { layout(.main) }

    static func layout(_ pattern: Pattern) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for pane in pattern.panes {
                NSBezierPath(roundedRect: pane, xRadius: 1.4, yRadius: 1.4).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
