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
            // A cap gives way to a narrow window; `widthLimit` then says by how much.
            setContentCompressionResistancePriority(
                cap == nil ? .defaultHigh : .defaultLow, for: .horizontal)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// The width the cap takes to show its whole title.
    var naturalWidth: CGFloat { attributedTitle.size().width.rounded(.up) + 2 * Self.titlePadding }

    /// The widest the cap may be, truncating its title, which the tool tip then gives in
    /// full; `nil` shows the whole title.
    var widthLimit: CGFloat? {
        didSet {
            toolTip = widthLimit.map { $0 < naturalWidth } == true ? title : nil
            guard widthLimit != oldValue else { return }
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        guard cap != nil else { return super.intrinsicContentSize }
        return NSSize(
            width: min(naturalWidth, widthLimit ?? naturalWidth), height: Self.capHeight)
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
        let text = NSMutableAttributedString(attributedString: attributedTitle)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        text.addAttribute(
            .paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        let height = text.size().height
        text.draw(
            in: NSRect(
                x: Self.titlePadding, y: (bounds.height - height) / 2,
                width: max(bounds.width - 2 * Self.titlePadding, 0), height: height))
    }

    /// The widest a key may be for keys of `widths` to fit `available` together: only the
    /// widest give up width, and end up equal. `nil` when all fit as they are.
    static func widthLimit(for widths: [CGFloat], within available: CGFloat) -> CGFloat? {
        var remaining = available
        for (index, width) in widths.sorted().enumerated() {
            let share = remaining / CGFloat(widths.count - index)
            if width > share { return max(share.rounded(.down), 0) }
            remaining -= width
        }
        return nil
    }
}
