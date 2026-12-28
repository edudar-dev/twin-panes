import AppKit

/// The line at a pane's top in its role's color; clicks pass through it.
final class PaneStripeView: NSView {
    static let height: CGFloat = 2

    var style: PaneStripeStyle? {
        didSet {
            isHidden = style == nil
            if style != oldValue { needsDisplay = true }
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        setAccessibilityIdentifier("paneStripe")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let style else { return }
        style.color.withAlphaComponent(style.opacity).setFill()
        bounds.fill(using: .sourceOver)
    }
}
