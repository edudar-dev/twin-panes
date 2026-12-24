import AppKit
import WorkspaceKit

/// Compact inline progress bar shown while a streamed Insert from File or large Paste
/// writes into the add buffer off the main actor.
@MainActor
final class StreamProgressBarView: NSView {
    static let barHeight: CGFloat = 30

    var onCancel: (() -> Void)?
    /// `nil` under a theme that leaves the bars as they are.
    var style: BarStyle? {
        didSet {
            progress.style = style
            needsDisplay = true
        }
    }

    let statusLabel = NSTextField(labelWithString: "")
    let progress = ThemedProgressBar()
    let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("streamProgressBar")

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setAccessibilityIdentifier("streamProgressLabel")

        cancelButton.controlSize = .small
        cancelButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked(_:))
        cancelButton.setAccessibilityIdentifier("streamProgressCancel")

        let row = NSStackView(views: [statusLabel, progress, cancelButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barHeight),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            progress.widthAnchor.constraint(equalToConstant: 120),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        chromeFill(orSystem: .windowBackgroundColor).setFill()
        bounds.fill()
        (style?.hairline ?? .separatorColor).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    func update(title: String, fraction: Double?) {
        if let fraction {
            let percent = Int((min(max(fraction, 0), 1) * 100.0).rounded())
            statusLabel.stringValue = "\(title) \(percent)%"
            progress.show(fraction: min(max(fraction, 0), 1))
        } else {
            statusLabel.stringValue = title
            progress.show(fraction: nil)
        }
    }

    @objc private func cancelClicked(_ sender: Any?) { onCancel?() }
}
