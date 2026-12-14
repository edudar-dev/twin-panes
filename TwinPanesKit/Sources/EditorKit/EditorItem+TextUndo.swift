import AppKit
import TwinPanesCore

/// Undo and redo from the text view (D71, docs/spec/editors.md#editable-text-mode).
extension EditorItem {
    /// Commits an input method's marked text first, as one more step, then goes back one
    /// step.
    func undoInText() {
        controller.textController?.endComposition()
        showInText(after: undo())
    }

    /// Commits an input method's marked text first, then goes forward one step.
    func redoInText() {
        controller.textController?.endComposition()
        showInText(after: redo())
    }

    /// The session already told the item, which started bringing the text up to date. The
    /// step's selection is applied when that ends, mapped from bytes to characters like a
    /// switch from Hex; the view isn't editable until then.
    private func showInText(after state: UndoStack.State?) {
        guard let state else { return NSSound.beep() }
        pendingTextSelection = state.selection
    }
}
