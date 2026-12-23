import AppKit
import TextEditKit

/// Follow in a tab showing text (docs/spec/editors.md#following-a-file): off until turned
/// on, not saved with the window.
extension EditorItem {
    public var isFollowing: Bool { session.isFollowing }

    /// Whether the text shown has its end in view.
    public var isViewingTextEnd: Bool {
        if let largeText { return largeText.isAtTextEnd }
        return textEditor?.isScrolledToEnd == true
    }

    /// Turns following on, which jumps to the end of the file, or off.
    public func setFollowing(_ following: Bool) {
        guard following != isFollowing, mode.usesTextSurface || !following else { return }
        session.setFollowing(following)
        largeText?.followsEnd = following
        textEditor?.followsEnd = following
        if following {
            if let largeText {
                largeText.scrollToEnd()
            } else {
                textEditor?.scrollToEnd()
            }
        }
        controller.syncFollow()
        updateStatus()
    }
}
