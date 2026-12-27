import AppKit

/// The header of a pane whose item draws no path of its own, such as an editor or a
/// Quick View: the path, then the role.
final class PaneHeaderView: NSView {
    /// As tall as a browser's path bar row, so the two panels' headers line up.
    static let height: CGFloat = 34
    private static let pathInset: CGFloat = 8
    private static let badgeInset: CGFloat = 6
    private static let separatorHeight: CGFloat = 1

    let pathLabel = NSTextField(labelWithString: "")
    let badge = PaneRoleBadge()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.font = .monospacedSystemFont(
            ofSize: NSFont.smallSystemFontSize, weight: .regular)
        // The end of a long path says the most.
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Inside the header's height, which stays that of a browser's path row.
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pathLabel)
        addSubview(badge)
        addSubview(separator)
        NSLayoutConstraint.activate([
            pathLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.pathInset),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: pathLabel.trailingAnchor),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.badgeInset),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: Self.separatorHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(path: String, style: PaneRoleStyle) {
        pathLabel.stringValue = path
        pathLabel.toolTip = path
        badge.style = style
    }
}
