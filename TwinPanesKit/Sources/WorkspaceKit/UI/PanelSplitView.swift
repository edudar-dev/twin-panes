import AppKit

/// The split between the two panels. The main frame hears what the user does to its
/// divider, which `NSSplitView` doesn't tell its delegate.
final class PanelSplitView: NSSplitView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        // The panels cover everything else, so a click that reaches the split view is on
        // the divider.
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            super.mouseDown(with: event)
        }
    }
}
