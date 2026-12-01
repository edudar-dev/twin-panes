import AppKit
import HexViewKit
import TwinPanesCore

/// Replace All in hex (docs/plans/M9a.md, D-k, D-l): up to `SpanRewrite.matchThreshold`
/// matches as one multi-range edit, one undo step. Counting runs as a search does, with
/// progress, Cancel and Esc. More matches than the threshold are refused for now; the span
/// rewrite that handles them is step 9b of the plan.
extension HexEditorViewController {
    /// Replaces every match of the bar's pattern with its replacement.
    @objc func editorReplaceAll(_ sender: Any?) {
        guard !findBar.field.stringValue.isEmpty else { return editorShowReplace(nil) }
        guard let pattern = currentPattern(), let source = searchSource else { return }
        let bytes: Data
        do {
            bytes = try findBar.replacement()
        } catch {
            findBar.show("\(error)", isError: true)
            return NSSound.beep()
        }
        let searcher = Searcher(source: source)
        // Stops past the threshold, so no match list grows beyond it.
        run { token, progress in
            try searcher.all(
                pattern, limit: SpanRewrite.matchThreshold, cancellation: token,
                progress: progress)
        } done: { [weak self] found, stale in
            guard let self else { return }
            if stale { return self.reportReplaceAllFailure(SpanRewriteError.fileEdited) }
            guard !found.ranges.isEmpty else {
                self.findBar.show("Not found")
                return NSSound.beep()
            }
            guard !found.isTruncated else {
                let limit = SpanRewrite.matchThreshold.formatted()
                self.findBar.show("More than \(limit) matches; nothing replaced", isError: true)
                return NSSound.beep()
            }
            self.replaceEach(found.ranges, with: bytes)
        }
    }

    /// At or below the threshold: one multi-range edit on the main actor.
    private func replaceEach(_ matches: [Range<UInt64>], with bytes: Data) {
        guard let item, let first = matches.first else { return }
        let replaced = first.lowerBound..<first.lowerBound + UInt64(bytes.count)
        do {
            try item.session.replace(
                matches.map { RangeReplacement($0, with: bytes) },
                selectionBefore: hexView.selection.range, selectionAfter: replaced)
        } catch {
            return reportReplaceAllFailure(error)
        }
        reportReplaced(matches.count, first: first, with: bytes)
    }

    /// Selects the first replacement and says how many were made, warning once when
    /// overwrite mode changed the file's length.
    private func reportReplaced(_ count: Int, first: Range<UInt64>, with bytes: Data) {
        hexView.select(first.lowerBound..<first.lowerBound + UInt64(bytes.count))
        let noun = count == 1 ? "match" : "matches"
        let message = [
            "Replaced \(count.formatted()) \(noun)", lengthWarning(replacing: first, with: bytes),
        ]
        .compactMap { $0 }.joined(separator: " · ")
        findBar.show(message)
        item?.host?.showStatus(message)
    }

    private func reportReplaceAllFailure(_ error: any Error) {
        let message =
            error as? SpanRewriteError == .fileEdited
            ? "The file was edited; Replace All stopped" : "Replace All failed: \(error)"
        findBar.show(message, isError: true)
        item?.host?.showStatus(message)
        NSSound.beep()
    }
}
