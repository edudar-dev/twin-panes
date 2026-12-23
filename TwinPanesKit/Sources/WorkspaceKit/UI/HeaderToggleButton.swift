import AppKit

/// An on/off control in an item header: an icon that shows whether it is on, with a tooltip
/// for its name.
public enum HeaderToggleButton {
    /// `label` names the toggle for accessibility and is the initial tooltip.
    ///
    /// The on state is left to AppKit, which fills the button with the accent color in an active
    /// window, under Graphite too.
    @MainActor
    public static func make(symbol: String, label: String) -> NSButton {
        let image =
            NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let button = NSButton(image: image, target: nil, action: nil)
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
