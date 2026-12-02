import AppKit
import TextEditKit
import TwinPanesCore

/// Replace and Replace & Find in the text mode (docs/plans/M9a.md, D-k): a text-view edit,
/// as typing over the match would be.
extension HexEditorViewController {
    private enum TextReplaceStep {
        case replace(Range<Int>, String)
        case findFirst
    }

    /// Replaces the selection if it is still a match, else finds the next match first.
    func replaceInText() {
        switch nextTextReplaceStep() {
        case .replace(let range, let text)?: _ = replaceTextMatch(range, with: text)
        case .findFirst?: findInText(.forward)
        case nil: break
        }
    }

    /// Replace, then find the next match after the replacement.
    func replaceAndFindInText() {
        switch nextTextReplaceStep() {
        case .replace(let range, let text)?:
            guard replaceTextMatch(range, with: text) else { return }
            findInText(.forward)
        case .findFirst?: findInText(.forward)
        case nil: break
        }
    }

    /// What Replace does now: replace the selection when it is still exactly a match of the
    /// pattern (read back to check), else find a match first. Nil, reported, when the
    /// pattern is empty or invalid or the text isn't ready to be edited.
    private func nextTextReplaceStep() -> TextReplaceStep? {
        guard item?.canReplaceInText == true, let text = textController else { return nil }
        guard !findBar.field.stringValue.isEmpty else {
            editorShowReplace(nil)
            return nil
        }
        guard let (_, search) = currentTextSearch() else { return nil }
        let selected = text.selectedUnits
        let template = findBar.replaceField.stringValue
        guard
            let replacement = search.replacement(
                forMatchAt: selected, in: text.shownText, template: template)
        else { return .findFirst }
        return .replace(selected, replacement)
    }

    private func replaceTextMatch(_ range: Range<Int>, with replacement: String) -> Bool {
        guard let text = textController, case .loaded(let loaded) = text.loadState else {
            return false
        }
        guard !loaded.byteMap.containsPlaceholder(in: range) else {
            reportTextReplaceFailure(.matchHoldsInvalidBytes)
            return false
        }
        // A refusal is reported by the view's owner, as it is for typed text.
        guard text.replace(units: range, with: replacement) else { return false }
        findBar.show("Replaced")
        return true
    }

    private func reportTextReplaceFailure(_ failure: TextReplaceFailure) {
        findBar.show(failure.message, isError: true)
        item?.host?.showStatus(failure.message)
        NSSound.beep()
    }
}
