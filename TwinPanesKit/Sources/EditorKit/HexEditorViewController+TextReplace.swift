import AppKit
import TextEditKit
import TwinPanesCore

/// Replace, Replace & Find and Replace All in the text mode (D72, docs/spec/editors.md#in-file-find-and-replace).
/// Replace is a text-view edit, as typing over the match would be; Replace All edits the
/// file's bytes in one step, as one multi-range edit or, above `SpanRewrite.matchThreshold`
/// matches, one span rewrite off the main actor.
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

    // MARK: Replace All

    func replaceAllInText() {
        guard item?.canReplaceInText == true, let text = textController,
            case .loaded(let loaded) = text.loadState
        else { return }
        guard !findBar.field.stringValue.isEmpty else { return editorShowReplace(nil) }
        guard let (_, search) = currentTextSearch() else { return }
        let shown = text.shownText
        let template = findBar.replaceField.stringValue
        let selectionBefore = item?.selectedBytesInText() ?? 0..<0
        run(staleStatus: nil) { token, _ in
            let replacements = try search.replacements(
                in: shown, template: template, cancellation: token)
            return ReplaceAllPlanner.byteEdits(for: replacements, in: shown, loaded: loaded)
        } done: { [weak self] plan, stale in
            guard let self else { return }
            if stale { return self.reportTextReplaceAllFailure(SpanRewriteError.fileEdited) }
            switch plan {
            case .failure(let failure): self.reportTextReplaceFailure(failure)
            case .success(let edits): self.replaceAll(edits, selectionBefore: selectionBefore)
            }
        }
    }

    private func replaceAll(_ edits: [RangeReplacement], selectionBefore: Range<UInt64>) {
        guard let first = edits.first, let last = edits.last else {
            findBar.show("Not found")
            return NSSound.beep()
        }
        if edits.count <= SpanRewrite.matchThreshold {
            replaceEach(edits, selectionBefore: selectionBefore)
        } else {
            rewrite(
                first.range.lowerBound..<last.range.upperBound, applying: edits,
                selectionBefore: selectionBefore)
        }
    }

    private func replaceEach(_ edits: [RangeReplacement], selectionBefore: Range<UInt64>) {
        guard let item, let first = edits.first else { return }
        do {
            try item.session.replace(
                edits, selectionBefore: selectionBefore,
                selectionAfter: Self.replaced(first))
        } catch {
            return reportTextReplaceAllFailure(error)
        }
        reportTextReplaced(edits.count)
    }

    private func rewrite(
        _ span: Range<UInt64>, applying edits: [RangeReplacement],
        selectionBefore: Range<UInt64>
    ) {
        guard let item, let first = edits.first else { return }
        let rewrite: SpanRewrite
        do {
            rewrite = try item.session.startSpanRewrite(of: span)
        } catch {
            return reportTextReplaceAllFailure(error)
        }
        run(staleStatus: nil) { token, progress in
            Result {
                try rewrite.write(
                    expectedLength: rewrite.longestResult(applying: edits), cancellation: token,
                    progress: { progress(UInt64($0 * Double(span.count)), UInt64(span.count)) }
                ) { try $0.applyEdits(edits) }
            }
        } done: { [weak self] result, _ in
            guard let self, let item = self.item else { return }
            do {
                try item.session.finishSpanRewrite(
                    try result.get(), selectionBefore: selectionBefore,
                    selectionAfter: Self.replaced(first))
                self.reportTextReplaced(edits.count)
            } catch {
                self.reportTextReplaceAllFailure(error)
            }
        }
        findBar.show("Replacing…")
    }

    private static func replaced(_ edit: RangeReplacement) -> Range<UInt64> {
        edit.range.lowerBound..<edit.range.lowerBound + UInt64(edit.bytes.count)
    }

    private func reportTextReplaced(_ count: Int) {
        let noun = count == 1 ? "match" : "matches"
        let message = "Replaced \(count.formatted()) \(noun)"
        findBar.show(message)
        item?.host?.showStatus(message)
    }

    private func reportTextReplaceFailure(_ failure: TextReplaceFailure) {
        findBar.show(failure.message, isError: true)
        item?.host?.showStatus(failure.message)
        NSSound.beep()
    }

    private func reportTextReplaceAllFailure(_ error: any Error) {
        let message =
            error as? SpanRewriteError == .fileEdited
            ? "The file was edited; Replace All stopped" : "Replace All failed: \(error)"
        findBar.show(message, isError: true)
        item?.host?.showStatus(message)
        NSSound.beep()
    }
}
