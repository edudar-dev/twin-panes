import AppKit
import TwinPanesCore

/// The About window: icon, name and version above an aligned grid of build facts, with a
/// button that copies them for a bug report. The stock About panel only takes a block of
/// centered text, which cannot line facts up.
@MainActor
final class AboutWindowController: NSWindowController {
    private static let iconSide: CGFloat = 96
    private static let margin: CGFloat = 24
    private static let sectionSpacing: CGFloat = 16
    private static let rowSpacing: CGFloat = 4
    private static let columnSpacing: CGFloat = 8
    private static let nameFontSize: CGFloat = 20
    private static let copiedTitleDuration = Duration.seconds(1.5)
    private static let copyTitle = "Copy Build Info"

    private let info: BuildInfo
    private let pasteboard: NSPasteboard
    private(set) lazy var copyButton = NSButton(
        title: Self.copyTitle, target: self, action: #selector(copyBuildInfo))

    init(info: BuildInfo, pasteboard: NSPasteboard = .general) {
        self.info = info
        self.pasteboard = pasteboard
        let window = NSWindow(
            contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        super.init(window: window)
        let content = makeContent()
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func copyBuildInfo() {
        pasteboard.clearContents()
        pasteboard.setString(info.plainText, forType: .string)
        copyButton.title = "Copied"
        Task { [weak self] in
            try? await Task.sleep(for: Self.copiedTitleDuration)
            self?.copyButton.title = Self.copyTitle
        }
    }

    private func makeContent() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: Self.iconSide).isActive = true
        icon.heightAnchor.constraint(equalToConstant: Self.iconSide).isActive = true

        let name = label(info.displayName, font: .boldSystemFont(ofSize: Self.nameFontSize))
        var header: [NSView] = [icon, name]
        if let versionLine = info.versionLine {
            header.append(label(versionLine, color: .secondaryLabelColor))
        }

        var footer: [NSView] = [copyButton]
        if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright")
            as? String
        {
            footer.append(
                label(
                    copyright, font: .systemFont(ofSize: NSFont.smallSystemFontSize),
                    color: .tertiaryLabelColor))
        }

        let stack = NSStackView(views: header + [makeGrid()] + footer)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = Self.rowSpacing
        stack.setCustomSpacing(Self.sectionSpacing, after: header[header.count - 1])
        stack.setCustomSpacing(Self.sectionSpacing, after: stack.views[header.count])
        stack.setCustomSpacing(Self.sectionSpacing, after: copyButton)
        return padded(stack)
    }

    /// Constraints, not stack edge insets: a vertical stack leaves those out of the fitting
    /// width, which put the widest row against the window's edges.
    private func padded(_ view: NSView) -> NSView {
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.margin),
            view.trailingAnchor.constraint(
                equalTo: container.trailingAnchor, constant: -Self.margin),
            view.bottomAnchor.constraint(
                equalTo: container.bottomAnchor, constant: -Self.margin),
        ])
        return container
    }

    private func makeGrid() -> NSGridView {
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let rows = info.rows.map { row -> [NSView] in
            let title = label(row.label, font: small, color: .secondaryLabelColor)
            let value = label(row.value, font: small)
            value.isSelectable = true
            if row.value == BuildInfo.sourceURL, let url = URL(string: row.value) {
                value.allowsEditingTextAttributes = true
                value.attributedStringValue = NSAttributedString(
                    string: row.value,
                    attributes: [.link: url, .font: small])
            }
            return [title, value]
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = Self.rowSpacing
        grid.columnSpacing = Self.columnSpacing
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        return grid
    }

    private func label(
        _ text: String, font: NSFont = .systemFont(ofSize: NSFont.systemFontSize),
        color: NSColor = .labelColor
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        return field
    }
}
