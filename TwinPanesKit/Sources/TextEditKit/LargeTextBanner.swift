import AppKit
import TwinPanesCore
import WorkspaceKit

/// Why a text is shown in the read-only viewer and not in the editor
/// (D75, docs/spec/editors.md#read-only-large-text-viewer).
public enum LargeTextReadOnlyReason: Equatable, Sendable {
    case fileTooLarge, lineTooLong

    var message: String {
        message(fileByteLimit: TextModeLimits.fileByteCount)
    }

    func message(fileByteLimit: UInt64) -> String {
        // Not `ByteCountFormatter`, which follows the locale and says MB and KB.
        let kibibyte = 1024
        let exceeded =
            switch self {
            case .fileTooLarge:
                "file exceeds \(Int(fileByteLimit) / (kibibyte * kibibyte)) MiB"
            case .lineTooLong: "line exceeds \(TextModeLimits.lineByteCount / kibibyte) KiB"
            }
        return "Read-only viewer (\(exceeded) text-editing limit)"
    }
}

/// The slim banner over the large-text viewer (D-g). It cannot be dismissed.
@MainActor
final class LargeTextBanner: NSView {
    var reason = LargeTextReadOnlyReason.fileTooLarge {
        didSet { label.stringValue = reason.message(fileByteLimit: fileByteLimit) }
    }
    var fileByteLimit: UInt64 = TextModeLimits.fileByteCount {
        didSet { label.stringValue = reason.message(fileByteLimit: fileByteLimit) }
    }
    /// Whether the file can be written, which names the button.
    var canSave = false {
        didSet { button.title = Self.buttonTitle(canSave: canSave) }
    }
    var onSwitchToHex: (@MainActor () -> Void)?

    let label = NSTextField(labelWithString: "")
    let button = NSButton(title: "", target: nil, action: nil)
    private static let height: CGFloat = 28
    private static let margin: CGFloat = 8

    init() {
        super.init(frame: .zero)
        label.stringValue = reason.message
        // For a panel too narrow for the whole message.
        label.allowsExpansionToolTips = true
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        // A narrow window cuts the message short instead of being held wide by it.
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.title = Self.buttonTitle(canSave: canSave)
        button.controlSize = .small
        button.font = label.font
        button.target = self
        button.action = #selector(buttonClicked(_:))
        let row = NSStackView()
        row.addView(label, in: .leading)
        row.addView(button, in: .trailing)
        row.edgeInsets = NSEdgeInsets(top: 0, left: Self.margin, bottom: 0, right: Self.margin)
        let separator = NSBox()
        separator.boxType = .separator
        for subview in [row, separator] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: separator.topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        chromeFill(orSystem: .windowBackgroundColor).setFill()
        dirtyRect.intersection(bounds).fill()
    }

    private static func buttonTitle(canSave: Bool) -> String {
        canSave ? "Edit in Hex" : "Switch to Hex"
    }

    @objc private func buttonClicked(_ sender: Any?) {
        onSwitchToHex?()
    }
}
