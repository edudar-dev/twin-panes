import AppKit

@MainActor
final class PanelStatusView: NSView {
    private let statusLabel = NSTextField(labelWithString: "")
    private let trailingStatusLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setAccessibilityIdentifier("statusLine")

        trailingStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        trailingStatusLabel.textColor = .secondaryLabelColor
        trailingStatusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        trailingStatusLabel.alignment = .right
        trailingStatusLabel.lineBreakMode = .byTruncatingTail
        trailingStatusLabel.setContentHuggingPriority(.required, for: .horizontal)
        trailingStatusLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        trailingStatusLabel.setAccessibilityIdentifier("statusTrailing")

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

    func update(message: String, trailing: String) {
        statusLabel.stringValue = message
        trailingStatusLabel.stringValue = trailing
    }
}
