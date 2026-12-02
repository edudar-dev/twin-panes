import AppKit

/// An `NSTextView` that tells its owner about the calls an input method makes. AppKit
/// doesn't always call a delegate method when a composition ends, and the delegate can't
/// tell `setMarkedText` from typing, so the owner learns of both here.
@MainActor
final class ComposingTextView: NSTextView {
    /// True while `setMarkedText` runs, so the delegate's `shouldChangeText` can tell the
    /// start of a composition from an ordinary edit.
    private(set) var isSettingMarkedText = false
    /// True while `onCompositionMayHaveEnded` runs after `insertText`, a commit:
    /// `setMarkedText("")` leaving nothing marked is a cancel.
    private(set) var isInsertingText = false
    /// True while `unmarkText` runs: AppKit implements it with `setMarkedText` and
    /// `insertText` calls of its own, which aren't ends of a composition.
    private var isUnmarking = false
    /// Called after every call that may have ended a composition.
    var onCompositionMayHaveEnded: (@MainActor () -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        isSettingMarkedText = true
        super.setMarkedText(
            string, selectedRange: selectedRange, replacementRange: replacementRange)
        isSettingMarkedText = false
        if !isUnmarking { onCompositionMayHaveEnded?() }
    }

    override func unmarkText() {
        isUnmarking = true
        super.unmarkText()
        isUnmarking = false
        onCompositionMayHaveEnded?()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard !isUnmarking else { return }
        isInsertingText = true
        onCompositionMayHaveEnded?()
        isInsertingText = false
    }
}
