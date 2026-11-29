import AppKit

@MainActor
final class PanelStatusView: NSView {
    private let modeButton = NSButton(title: "", target: nil, action: nil)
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

        modeButton.translatesAutoresizingMaskIntoConstraints = false
        modeButton.bezelStyle = .inline
        modeButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        modeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        modeButton.setAccessibilityIdentifier("statusAction")
        addSubview(modeButton)
        addSubview(statusLabel)
        addSubview(trailingStatusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            statusLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            modeButton.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 8),
            modeButton.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            trailingStatusLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: modeButton.trailingAnchor, constant: 12),
            trailingStatusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trailingStatusLabel.firstBaselineAnchor.constraint(
                equalTo: statusLabel.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(message: String, trailing: String, item: (any WorkspaceItem)? = nil) {
        modeButton.title = item?.statusAction?.title ?? ""
        modeButton.action = item?.statusAction?.action
        modeButton.target = item?.viewController
        modeButton.isHidden = item?.statusAction == nil
        statusLabel.stringValue = message
        trailingStatusLabel.stringValue = trailing
    }
}
