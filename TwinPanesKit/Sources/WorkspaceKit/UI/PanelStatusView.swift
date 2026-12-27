import AppKit

@MainActor
final class PanelStatusView: NSView {
    private static let hairlineThickness: CGFloat = 1
    /// Below the trailing status, so the message truncates first. Both stay below the
    /// priority the split view holds a panel with, so neither widens it.
    private static let messageResistance = NSLayoutConstraint.Priority(
        NSLayoutConstraint.Priority.defaultLow.rawValue - 1)

    private let statusLabel = NSTextField(labelWithString: "")
    private let trailingStatusLabel = NSTextField(labelWithString: "")

    /// `nil` under a theme that leaves the footers as they are.
    var style: BarStyle? {
        didSet {
            guard style != oldValue else { return }
            applyStyle()
            needsDisplay = true
        }
    }

    init() {
        super.init(frame: .zero)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(
            Self.messageResistance, for: .horizontal)
        statusLabel.setAccessibilityIdentifier("statusLine")

        trailingStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        trailingStatusLabel.alignment = .right
        trailingStatusLabel.lineBreakMode = .byTruncatingTail
        trailingStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        trailingStatusLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        trailingStatusLabel.setAccessibilityIdentifier("statusTrailing")

        applyStyle()
        addSubview(statusLabel)
        addSubview(trailingStatusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            statusLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            trailingStatusLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: statusLabel.trailingAnchor, constant: 12),
            trailingStatusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trailingStatusLabel.firstBaselineAnchor.constraint(
                equalTo: statusLabel.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applyStyle() {
        let size = NSFont.smallSystemFontSize
        let font: NSFont =
            style == nil
            ? .systemFont(ofSize: size) : .monospacedSystemFont(ofSize: size, weight: .regular)
        for label in [statusLabel, trailingStatusLabel] {
            label.font = font
            label.textColor = style?.text ?? .secondaryLabelColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let style else { return }
        style.hairline.setFill()
        NSRect(
            x: 0, y: bounds.maxY - Self.hairlineThickness, width: bounds.width,
            height: Self.hairlineThickness
        ).fill()
    }

    func update(message: String, trailing: String) {
        statusLabel.stringValue = message
        trailingStatusLabel.stringValue = trailing
    }
}
