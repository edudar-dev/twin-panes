import AppKit

/// Floats over a followed text whose view is scrolled away from the end, to take it back
/// (docs/spec/editors.md#following-a-file). It never takes the keyboard from the text.
final class ScrollToEndButton: NSButton {
    private static let bottomMargin: CGFloat = 12
    private static let padding = NSSize(width: 16, height: 8)
    private static let cornerRadius: CGFloat = 8

    private var onPress: (@MainActor () -> Void)?

    /// Puts the button over the bottom of `surface`, hidden.
    static func install(
        in surface: NSView, action: @escaping @MainActor () -> Void
    )
        -> ScrollToEndButton
    {
        let title = "Scroll to End"
        let button = ScrollToEndButton(frame: .zero)
        button.title = title
        button.image = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.isBordered = false
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.refusesFirstResponder = true
        button.toolTip = "Scroll to the end and keep following"
        button.setAccessibilityIdentifier("scrollToEnd")
        button.onPress = action
        button.target = button
        button.action = #selector(press)
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            button.bottomAnchor.constraint(
                equalTo: surface.bottomAnchor, constant: -bottomMargin),
        ])
        return button
    }

    @objc private func press() { onPress?() }

    override var intrinsicContentSize: NSSize {
        let content = super.intrinsicContentSize
        return NSSize(
            width: content.width + Self.padding.width,
            height: content.height + Self.padding.height)
    }

    /// An opaque plate in semantic colors, so that the text under it can't show through in
    /// either appearance.
    override func draw(_ dirtyRect: NSRect) {
        let plate = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius)
        NSColor.windowBackgroundColor.setFill()
        plate.fill()
        (isHighlighted ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        plate.stroke()
        super.draw(dirtyRect)
    }

    /// The text under the button would otherwise give it the I-beam.
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
