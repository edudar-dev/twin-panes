import AppKit
import HexViewKit
import TwinPanesCore

/// Replace All in hex (D72, docs/spec/editors.md#in-file-find-and-replace): up to `SpanRewrite.matchThreshold`
/// matches as one multi-range edit, more as one span rewrite off the main actor. Either
/// way it is one undo step; progress, Cancel and Esc work as they do for a search.
extension HexEditorViewController {
    /// What the first pass found: the matches up to the threshold, and, when there are
    /// more, the last match, which ends the span to rewrite. No list past the threshold.
    private struct ReplaceAllScan: Sendable {
        let found: Searcher.AllMatches
        let last: Range<UInt64>?
    }

    /// Replaces every match of the bar's pattern with its replacement.
    @objc func editorReplaceAll(_ sender: Any?) {
        guard item?.mode.usesTextSurface != true else { return replaceAllInText() }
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
        run(staleStatus: nil) { token, progress in
            let found = try searcher.all(
                pattern, limit: SpanRewrite.matchThreshold, cancellation: token,
                progress: progress)
            guard found.isTruncated else { return ReplaceAllScan(found: found, last: nil) }
            let last = try searcher.next(
                pattern, from: source.length, direction: .backward, wraps: false,
                cancellation: token)
            return ReplaceAllScan(found: found, last: last?.range)
        } done: { [weak self] scan, stale in
            guard let self else { return }
            if stale { return self.reportReplaceAllFailure(SpanRewriteError.fileEdited) }
            guard let first = scan.found.ranges.first else {
                self.findBar.show("Not found")
                return NSSound.beep()
            }
            if let last = scan.last {
                self.rewrite(first.lowerBound..<last.upperBound, replacing: pattern, with: bytes)
            } else {
                self.replaceEach(scan.found.ranges, with: bytes)
            }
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

    /// Above the threshold: finds and writes in one pass over `span` (first match to last)
    /// off the main actor, then swaps the span for the new bytes.
    private func rewrite(
        _ span: Range<UInt64>, replacing pattern: SearchPattern, with bytes: Data
    ) {
        guard let item else { return }
        let rewrite: SpanRewrite
        do {
            rewrite = try item.session.startSpanRewrite(of: span)
        } catch {
            return reportReplaceAllFailure(error)
        }
        let selectionBefore = hexView.selection.range
        run(staleStatus: nil) { token, progress in
            Result {
                var count = 0
                let written = try rewrite.write(
                    expectedLength: rewrite.longestResult(replacing: pattern, with: bytes),
                    cancellation: token,
                    progress: { progress(UInt64($0 * Double(span.count)), UInt64(span.count)) }
                ) { writer in count = try writer.replaceMatches(of: pattern, with: bytes) }
                return (written, count)
            }
        } done: { [weak self] result, _ in
            guard let self, let item = self.item else { return }
            let first = span.lowerBound..<span.lowerBound + UInt64(pattern.count)
            do {
                let (written, count) = try result.get()
                try item.session.finishSpanRewrite(
                    written, selectionBefore: selectionBefore,
                    selectionAfter: span.lowerBound..<span.lowerBound + UInt64(bytes.count))
                self.reportReplaced(count, first: first, with: bytes)
            } catch {
                self.reportReplaceAllFailure(error)
            }
        }
        findBar.show("Replacing…")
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
