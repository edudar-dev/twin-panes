import AppKit

/// One key of the function-key bar: a borderless button as AppKit draws it, or, with a
/// cap, a bordered keycap around its title.
final class KeycapButton: NSButton {
    static let capHeight: CGFloat = 18
    private static let titlePadding: CGFloat = 4
    private static let cornerRadius: CGFloat = 4
    private static let borderWidth: CGFloat = 1

    struct Cap: Equatable {
        let face: NSColor
        let border: NSColor
    }

    /// `nil` leaves the button as AppKit draws it.
    var cap: Cap? {
        didSet {
            guard cap != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override var intrinsicContentSize: NSSize {
        guard cap != nil else { return super.intrinsicContentSize }
        let title = attributedTitle.size().width.rounded(.up)
        return NSSize(width: title + 2 * Self.titlePadding, height: Self.capHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cap else { return super.draw(dirtyRect) }
        let inset = Self.borderWidth / 2
        let outline = NSBezierPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius)
        cap.face.setFill()
        outline.fill()
        outline.lineWidth = Self.borderWidth
        cap.border.setStroke()
        outline.stroke()
        drawCapTitle()
    }

    private func drawCapTitle() {
        let height = attributedTitle.size().height
        attributedTitle.draw(at: NSPoint(x: Self.titlePadding, y: (bounds.height - height) / 2))
    }
}
