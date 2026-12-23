import AppKit

/// An on/off control in an item header: an icon that shows whether it is on, with a tooltip
/// for its name.
public enum HeaderToggleButton {
    /// `label` names the toggle for accessibility and is the initial tooltip.
    @MainActor
    public static func make(symbol: String, label: String) -> NSButton {
        let off =
            NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let accent = NSImage.SymbolConfiguration(paletteColors: [.controlAccentColor])
        let button = AccentToggle(frame: .zero)
        button.offImage = off
        button.onImage = off.withSymbolConfiguration(accent) ?? off
        button.image = off
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .push
        button.controlSize = .small
        button.imagePosition = .imageOnly
        button.toolTip = label
        button.setAccessibilityLabel(label)
        // Above the labels, so a narrow panel clips those before it pinches an icon, and
        // below a divider drag, so the icon never holds the divider.
        let keepsIcon = NSLayoutConstraint.Priority(
            NSLayoutConstraint.Priority.dragThatCannotResizeWindow.rawValue - 1)
        button.setContentCompressionResistancePriority(keepsIcon, for: .horizontal)
        return button
    }
}

/// The stock on state is only a slightly darker grey, so the icon takes the accent color too.
/// `contentTintColor` does nothing on a bezelled button, hence a second image.
private final class AccentToggle: NSButton {
    var offImage: NSImage?
    var onImage: NSImage?

    override class var cellClass: AnyClass? {
        get { AccentToggleCell.self }
        set {}
    }
}

/// The cell, because a click changes its state without going through the button's.
private final class AccentToggleCell: NSButtonCell {
    override var state: NSControl.StateValue {
        didSet {
            guard let toggle = controlView as? AccentToggle else { return }
            toggle.image = state == .on ? toggle.onImage : toggle.offImage
        }
    }
}
