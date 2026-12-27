import AppKit

/// The split between the panels, shown on their divider while it is being resized. It
/// takes no room in the layout, and clicks pass through it.
final class DividerPercentageView: NSView {
    private static let padding = NSSize(width: 7, height: 3)
    private static let cornerRadius: CGFloat = 5

    /// What the view shows for a left panel that has `leftFraction` of the panels' width.
    static func text(leftFraction: Double) -> String {
        // The right side is what the left leaves, so the two always add up to 100.
        let left = Int((leftFraction * 100).rounded())
        return "\(left)% / \(100 - left)%"
    }

    private(set) var text = "" {
        didSet { needsDisplay = true }
    }

    private var attributedText: NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(
                    ofSize: NSFont.smallSystemFontSize, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityIdentifier("dividerPercentage")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sizes the view to its text and centers it on `center`, in its superview.
    func show(leftFraction: Double, centeredAt center: NSPoint) {
        text = Self.text(leftFraction: leftFraction)
        let textSize = attributedText.size()
        let width = ceil(textSize.width) + 2 * Self.padding.width
        let height = ceil(textSize.height) + 2 * Self.padding.height
        frame = NSRect(
            x: (center.x - width / 2).rounded(), y: (center.y - height / 2).rounded(),
            width: width, height: height)
        isHidden = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius)
        chromeFill(orSystem: .windowBackgroundColor).setFill()
        pill.fill()
        NSColor.separatorColor.setStroke()
        pill.stroke()
        attributedText.draw(at: NSPoint(x: Self.padding.width, y: Self.padding.height))
    }
}
