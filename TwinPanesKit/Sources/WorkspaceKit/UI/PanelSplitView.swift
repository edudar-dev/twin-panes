import AppKit

/// The split between the two panels. The main frame hears what the user does to its
/// divider, which `NSSplitView` doesn't tell its delegate.
final class PanelSplitView: NSSplitView {
    var onDoubleClick: (() -> Void)?
    var onDragEnd: (() -> Void)?
    /// Whether the user holds the divider, so resizes now are theirs.
    private(set) var isDragging = false

    override func mouseDown(with event: NSEvent) {
        // A click that a view inside a panel leaves unhandled comes up the responder chain
        // to here, too.
        guard let superview,
            hitTest(superview.convert(event.locationInWindow, from: nil)) === self
        else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            trackDrag { super.mouseDown(with: event) }
        }
    }

    /// Runs `tracking`, which returns when the user lets go of the divider.
    func trackDrag(_ tracking: () -> Void) {
        isDragging = true
        defer {
            isDragging = false
            onDragEnd?()
        }
        tracking()
    }
}
