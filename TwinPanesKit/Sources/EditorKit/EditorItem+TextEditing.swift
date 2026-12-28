import AppKit
import HexViewKit
import TextEditKit
import TwinPanesCore

/// Typing in the text view reaches the session (D71, docs/spec/editors.md#editable-text-mode).
extension EditorItem {
    /// Writes a typing edit into the session as one undo step, extending the last one when
    /// the typing carries on at the cursor within `typingPause`. False reports a refusal,
    /// and the text view then leaves its text as it was.
    func applyTextEdit(_ edit: TextByteEdit, now: ContinuousClock.Instant = .now) -> Bool {
        guard prepareForEdit() else { return false }
        let continues =
            lastTyping.map {
                $0.kind == .typing && $0.column == .text && now - $0.time < Self.typingPause
                    && edit.range.isEmpty && !edit.bytes.isEmpty && edit.selectionBefore.isEmpty
                    && edit.selectionBefore.lowerBound == $0.cursorAfter
            } ?? false
        applyingTextEdit = true
        defer { applyingTextEdit = false }
        do {
            try session.replace(
                edit.range, with: edit.bytes, selectionBefore: edit.selectionBefore,
                selectionAfter: edit.selectionAfter, coalescing: continues)
        } catch {
            reportEditError(error, at: edit.range.lowerBound)
            return false
        }
        lastTyping = Typing(
            kind: .typing, column: .text, cursorAfter: edit.selectionAfter.lowerBound, time: now)
        return true
    }

    /// Writes an edit over several selections into the session as one undo step that never
    /// extends a typing burst and ends it. False reports a refusal.
    func applyTextEdits(_ edit: TextMultiByteEdit) -> Bool {
        guard prepareForEdit() else { return false }
        applyingTextEdit = true
        defer { applyingTextEdit = false }
        do {
            try session.replace(
                edit.replacements, selectionBefore: edit.selectionBefore,
                selectionAfter: edit.selectionAfter)
        } catch {
            reportEditError(error, at: edit.replacements.first?.range.lowerBound)
            return false
        }
        lastTyping = nil
        return true
    }

    /// Whether the text view may take edits: the file is writable, and the view is neither
    /// being brought up to date nor having its text rewritten, when its byte map may
    /// describe another version than the session's.
    var isTextEditable: Bool {
        canSave && !isMarkdownPreviewOnly && textSync == nil && textRewrite == nil
    }

    /// Call when an input of `isTextEditable` may have changed. Nothing else sets the
    /// view's `canEdit` once it is built.
    func updateTextEditability() {
        controller.textController?.canEdit = isTextEditable
        controller.largeTextController?.canSave = canSave
    }

    /// Whether Replace and Replace All can edit the text now: in Text, editable, with the
    /// shown text loaded and the same as the session's, and nothing else rewriting it.
    /// Marked text can extend past the session's byte map until composition ends.
    var canReplaceInText: Bool {
        guard mode.usesTextSurface, !isMarkdownPreviewOnly, canSave, textRewrite == nil,
            textSync == nil, textRevision == contentRevision,
            textView?.hasMarkedText() == false, case .loaded = textEditor?.loadState
        else { return false }
        return true
    }

    /// The text view refused a character the file's encoding can't hold (D-h).
    func reportUnencodable(_ refused: UnencodableCharacter) {
        host?.showStatus(TextStatus.refusalMessage(for: refused))
    }
}
