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
    /// The owner's undo history stands in for the view's own undo manager, which stays
    /// unused (D-e). Without an owner, Undo and Redo are disabled.
    var onUndo: (@MainActor () -> Void)?
    var onRedo: (@MainActor () -> Void)?
    var canUndo: (@MainActor () -> Bool)?
    var canRedo: (@MainActor () -> Bool)?

    @objc func undo(_ sender: Any?) { onUndo?() }
    @objc func redo(_ sender: Any?) { onRedo?() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        validatedUndoState(of: item) ?? super.validateUserInterfaceItem(item)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let isEnabled = validatedUndoState(of: menuItem) else {
            return super.validateMenuItem(menuItem)
        }
        // The titles the hex view gives the same items.
        switch menuItem.action {
        case #selector(undo(_:)): menuItem.title = isEnabled ? "Undo Typing" : "Undo"
        default: menuItem.title = isEnabled ? "Redo Typing" : "Redo"
        }
        return isEnabled
    }

    /// Whether Undo or Redo is enabled, or nil for any other item.
    private func validatedUndoState(of item: any NSValidatedUserInterfaceItem) -> Bool? {
        switch item.action {
        case #selector(undo(_:)): canUndo?() ?? false
        case #selector(redo(_:)): canRedo?() ?? false
        default: nil
        }
    }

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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        func mark(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(mark)
        }
        mark(self)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard !isUnmarking else { return }
        isInsertingText = true
        onCompositionMayHaveEnded?()
        isInsertingText = false
    }
}
