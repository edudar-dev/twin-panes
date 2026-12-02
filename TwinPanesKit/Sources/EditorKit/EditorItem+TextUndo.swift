import AppKit
import TwinPanesCore

/// Undo and redo from the text view (docs/plans/M9a.md, D-e, D-f).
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

    /// The session already told the item, which started a full reload of the text (step 15
    /// of the plan replaces it with a diff). The step's selection is applied when the load
    /// ends, mapped from bytes to characters like a switch from Hex; the view isn't editable
    /// until then.
    private func showInText(after state: UndoStack.State?) {
        guard let state else { return NSSound.beep() }
        pendingTextSelection = state.selection
    }
}
