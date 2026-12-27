import AppKit

/// The find bar's status text, with a search's progress beside it. The bar gives it the
/// same room whatever it shows, so neither a search nor a long status changes the bar's
/// height (docs/spec/editors.md#narrow-panels).
final class FindStatusView: NSView {
    let label = NSTextField(labelWithString: "")
    let progress = NSProgressIndicator()

    private static let progressWidth: CGFloat = 80
    private static let spacing: CGFloat = 8

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        progress.style = .bar
        progress.controlSize = .small
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true
        addSubview(label)
        addSubview(progress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: label.intrinsicContentSize.height)
    }

    override func layout() {
        super.layout()
        let room =
            progress.isHidden ? bounds.width : bounds.width - Self.progressWidth - Self.spacing
        let labelSize = label.intrinsicContentSize
        let labelWidth = max(0, min(labelSize.width, room))
        place(label, x: 0, width: labelWidth, height: labelSize.height)
        place(
            progress, x: labelWidth + Self.spacing, width: Self.progressWidth,
            height: progress.intrinsicContentSize.height)
    }

    private func place(_ view: NSView, x: CGFloat, width: CGFloat, height: CGFloat) {
        let aligned = NSRect(
            x: x, y: ((bounds.height - height) / 2).rounded(.down), width: width, height: height)
        view.frame = view.frame(forAlignmentRect: aligned)
    }
}
