import AppKit
import TextEditKit
import TwinPanesCore

/// Text › Line Endings (D72, D73, docs/spec/editors.md#editable-text-mode): every line ending of the text becomes one
/// kind, as one undo step through the span rewrite (D72). The encoding and the byte order
/// mark stay, so nothing is recorded for the encoding (`noteConversion`) and the text view
/// takes the result as a window like any other change of the session.
extension EditorItem {
    /// The line endings the text view's text has, nil before it has loaded.
    public var textLineEndings: LineEndingCounts? {
        if let largeText { return largeText.status.lineEndings }
        guard case .loaded(let loaded) = textEditor?.loadState else { return nil }
        return loaded.lineEndings
    }

    /// Whether converting to `target` applies now: in Text, editable, with the current text
    /// loaded and nothing else rewriting it, and the text has an ending of another kind.
    public func canConvertLineEndings(to target: LineEnding) -> Bool {
        guard largeText == nil, mode.usesTextSurface, canSave, textRewrite == nil, textSync == nil,
            textRevision == contentRevision, let counts = textLineEndings
        else { return false }
        let hasEndings = counts.lf + counts.crlf + counts.cr > 0
        return hasEndings && (counts.isMixed || counts.dominant != target)
    }

    /// Rewrites every line ending of the text as `target` off the main actor, then swaps
    /// the result in as one undo step; the status line follows the progress and says how it
    /// ended. Does nothing unless `canConvertLineEndings(to:)`. The text view can't be
    /// edited meanwhile; await `finishTextLoad()` for the new text.
    public func convertLineEndings(to target: LineEnding) {
        guard canConvertLineEndings(to: target),
            case .loaded(let loaded) = controller.textController?.loadState
        else { return }
        let textStart = min(UInt64(loaded.detection.byteOrderMarkLength), session.length)
        let rewrite: SpanRewrite
        do {
            rewrite = try session.startSpanRewrite(of: textStart..<session.length)
        } catch {
            return reportLineEndingFailure(error)
        }
        let encoding = loaded.detection.encoding
        let selectionBefore = selectedBytesInText() ?? 0..<0
        host?.showStatus(Self.convertingLineEndingsStatus(fraction: 0))
        textRewrite = Task { [weak self] in
            let progress: SpanRewrite.Progress = { fraction in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.host?.showStatus(Self.convertingLineEndingsStatus(fraction: fraction))
                    }
                }
            }
            let result: Result<SpanRewrite.Written, any Error>
            do {
                result = .success(
                    try await Searcher.run { token in
                        try rewrite.rewriteLineEndings(
                            in: encoding, to: target, cancellation: token, progress: progress)
                    })
            } catch {
                result = .failure(error)
            }
            self?.finishLineEndingConversion(result, selectionBefore: selectionBefore)
        }
    }

    private static func convertingLineEndingsStatus(fraction: Double) -> String {
        let percentScale = 100.0
        return "Converting line endings… \(Int((fraction * percentScale).rounded()))%"
    }

    private func finishLineEndingConversion(
        _ result: Result<SpanRewrite.Written, any Error>, selectionBefore: Range<UInt64>
    ) {
        textRewrite = nil
        do {
            try session.finishSpanRewrite(
                try result.get(), selectionBefore: selectionBefore, selectionAfter: 0..<0)
        } catch is CancellationError {
            host?.showStatus("Conversion of line endings cancelled")
        } catch {
            reportLineEndingFailure(error)
        }
        if mode.usesTextSurface { syncTextWithSession() }
    }

    private func reportLineEndingFailure(_ error: any Error) {
        let message =
            error as? SpanRewriteError == .fileEdited
            ? "The file was edited; the conversion stopped"
            : "Converting line endings failed: \(error)"
        host?.showStatus(message)
        NSSound.beep()
    }
}
