import AppKit

/// A pane header's role dot and label. Without a style it takes no room, so a header can
/// keep it constrained at its trailing edge under every theme.
public final class PaneRoleBadge: NSView {
    private static let dotDiameter: CGFloat = 6
    /// Between the path and the dot.
    private static let leadingGap: CGFloat = 8
    /// Between the dot and the label.
    private static let dotGap: CGFloat = 5
    private static let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
    /// Extra points between letters, which small capitals need to stay apart.
    private static let tracking = 0.5

    public var style: PaneRoleStyle? {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // The path gives way in a narrow pane, never the role.
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var label: NSAttributedString? {
        style.map {
            NSAttributedString(
                string: $0.role.label,
                attributes: [.font: Self.font, .foregroundColor: $0.ink, .kern: Self.tracking])
        }
    }

    public override var intrinsicContentSize: NSSize {
        guard let size = label?.size() else { return .zero }
        let width = Self.leadingGap + Self.dotDiameter + Self.dotGap + size.width
        return NSSize(width: width.rounded(.up), height: size.height.rounded(.up))
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let style, let label else { return }
        style.dot.setFill()
        NSBezierPath(
            ovalIn: NSRect(
                x: Self.leadingGap, y: (bounds.height - Self.dotDiameter) / 2,
                width: Self.dotDiameter, height: Self.dotDiameter)
        ).fill()
        label.draw(
            at: NSPoint(
                x: Self.leadingGap + Self.dotDiameter + Self.dotGap,
                y: (bounds.height - label.size().height) / 2))
    }
}
