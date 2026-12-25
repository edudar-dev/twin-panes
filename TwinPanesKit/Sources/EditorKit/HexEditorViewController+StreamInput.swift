import AppKit
import HexViewKit
import TwinPanesCore

/// Streamed Insert from File and large Paste (> `HexCopy.streamPasteThreshold`) off the
/// main actor through `SpanRewrite`, with inline progress, cancel, one logical undo step,
/// and crash recovery (docs/spec/editors.md#hex-mode).
extension HexEditorViewController {
    var isStreamingInput: Bool { streamInputTask != nil }

    @objc func insertFromFile(_ sender: Any?) {
        guard let item, item.canSave, !isStreamingInput, let window = view.window else {
            return NSSound.beep()
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Insert"
        panel.message = "Choose a file whose bytes to insert at the cursor."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.insertFile(at: url, scope: SecurityScope(url: url))
        }
    }

    /// Streams `url` into the session at the current cursor/selection as one undo step.
    func insertFile(at url: URL, scope: SecurityScope? = nil) {
        guard let item, item.canSave, !isStreamingInput else { return NSSound.beep() }
        let isInsertMode = hexView.isInsertMode
        let selectionBefore = hexView.selection.range
        let start = selectionBefore.lowerBound
        let span = hexView.selection.isCursorOnly ? start..<start : selectionBefore
        let rewrite: SpanRewrite
        do {
            rewrite = try item.session.startSpanRewrite(of: span)
        } catch {
            item.reportEditError(error, at: start)
            return NSSound.beep()
        }
        let fileName = url.lastPathComponent
        runStreamInput(title: "Inserting \(fileName)…") { token, progress in
            try withExtendedLifetime(scope) {
                try rewrite.writeFile(at: url, cancellation: token, progress: progress)
            }
        } finish: { [weak self] result in
            guard let self, let item = self.item else { return }
            do {
                let written = try result.get()
                let inserted = written.added.upperBound - written.added.lowerBound
                let selectionAfter = self.selectionAfterStreamEdit(
                    start: start, replacedCount: written.span.upperBound - written.span.lowerBound,
                    insertedCount: inserted, isInsertMode: isInsertMode,
                    currentLength: written.base.length)
                try item.session.finishSpanRewrite(
                    written, selectionBefore: selectionBefore, selectionAfter: selectionAfter)
                self.hexView.select(selectionAfter)
                let lengthNote =
                    !isInsertMode && inserted != (written.span.upperBound - written.span.lowerBound)
                    ? " · the file's length changed" : ""
                item.host?.showStatus(
                    "Inserted \(inserted.formatted()) bytes from \(fileName)\(lengthNote)")
            } catch is CancellationError {
                item.host?.showStatus("Insert from File cancelled")
            } catch {
                self.reportStreamFailure("Insert from File", error: error)
            }
        }
    }

    func hexView(_ view: HexView, streamPaste utf8Data: Data, format: HexCopy.Format) -> Bool {
        guard let item, item.canSave, !isStreamingInput else { return false }
        let isInsertMode = view.isInsertMode
        let selectionBefore = view.selection.range
        let start = selectionBefore.lowerBound
        let span: Range<UInt64> =
            isInsertMode
            ? (view.selection.isCursorOnly ? start..<start : selectionBefore)
            : start..<start
        let maxBytes: UInt64? = isInsertMode ? nil : (item.length - start)
        let rewrite: SpanRewrite
        do {
            rewrite = try item.session.startSpanRewrite(of: span)
        } catch {
            item.reportEditError(error, at: start)
            NSSound.beep()
            return true
        }
        let rawBound: UInt64
        switch format {
        case .hex: rawBound = UInt64(utf8Data.count / 2)
        case .text(.ascii), .text(.latin1), .text(.utf8), .text(.ebcdicCP037):
            rawBound = UInt64(utf8Data.count)
        case .text(.utf16LittleEndian), .text(.utf16BigEndian):
            rawBound = UInt64(utf8Data.count) * 2
        }
        let expectedSpace = maxBytes.map { min(rawBound, $0) } ?? rawBound
        runStreamInput(title: "Pasting…") { token, progress in
            let written = try rewrite.write(
                expectedLength: expectedSpace, cancellation: token, progress: progress
            ) { writer in
                _ = try HexPasteParser.streamParse(
                    utf8Data, as: format, maxBytes: maxBytes,
                    isCancelled: { token.isCancelled },
                    onProgress: { writer.reportProgress($0) },
                    onChunk: { try writer.append($0) })
            }
            let addedCount = written.added.upperBound - written.added.lowerBound
            return isInsertMode ? written : written.replacing(start..<(start + addedCount))
        } finish: { [weak self] result in
            guard let self, let item = self.item else { return }
            do {
                let written = try result.get()
                let pasted = written.added.upperBound - written.added.lowerBound
                let selectionAfter = self.selectionAfterStreamEdit(
                    start: start, replacedCount: written.span.upperBound - written.span.lowerBound,
                    insertedCount: pasted, isInsertMode: isInsertMode,
                    currentLength: written.base.length)
                try item.session.finishSpanRewrite(
                    written, selectionBefore: selectionBefore, selectionAfter: selectionAfter)
                self.hexView.select(selectionAfter)
                item.host?.showStatus("Pasted \(pasted.formatted()) bytes")
            } catch is CancellationError {
                item.host?.showStatus("Paste cancelled")
            } catch let failure as HexPasteParser.Failure {
                item.host?.showStatus(failure.localizedDescription)
                NSSound.beep()
            } catch {
                self.reportStreamFailure("Paste", error: error)
            }
        }
        return true
    }

    func cancelStreamInput() {
        guard let task = streamInputTask else { return }
        task.cancel()
        streamInputTask = nil
        streamInputGeneration += 1
        streamProgressBar.isHidden = true
        applyVisibility()
        item?.host?.showStatus("Cancelled")
        onStreamInputFinished?()
    }

    private func runStreamInput(
        title: String,
        work:
            @escaping @Sendable (SearchCancellation, @escaping SpanRewrite.Progress) throws ->
            SpanRewrite.Written,
        finish: @escaping @MainActor (Result<SpanRewrite.Written, any Error>) -> Void
    ) {
        streamInputGeneration += 1
        let generation = streamInputGeneration
        streamProgressBar.update(title: title, fraction: 0)
        streamProgressBar.isHidden = false
        applyVisibility()
        item?.host?.showStatus(title)

        let progress: SpanRewrite.Progress = { [weak self] fraction in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.streamInputGeneration == generation,
                        self.isStreamingInput
                    else { return }
                    self.streamProgressBar.update(title: title, fraction: fraction)
                }
            }
        }

        streamInputTask = Task { [weak self] in
            let result: Result<SpanRewrite.Written, any Error>
            do {
                result = .success(
                    try await Searcher.run { token in try work(token, progress) })
            } catch {
                result = .failure(error)
            }
            guard let self, self.streamInputGeneration == generation else { return }
            self.streamInputTask = nil
            self.streamProgressBar.isHidden = true
            self.applyVisibility()
            finish(result)
            self.onStreamInputFinished?()
        }
    }

    private func selectionAfterStreamEdit(
        start: UInt64, replacedCount: UInt64, insertedCount: UInt64,
        isInsertMode: Bool, currentLength: UInt64
    ) -> Range<UInt64> {
        let newLength = currentLength - replacedCount + insertedCount
        if isInsertMode {
            let cursor = start + insertedCount
            return cursor..<cursor
        }
        guard newLength > 0 else { return 0..<0 }
        let cursor = min(start + insertedCount, newLength - 1)
        return cursor..<min(cursor + 1, newLength)
    }

    private func reportStreamFailure(_ operation: String, error: any Error) {
        let message: String
        if error as? SpanRewriteError == .fileEdited {
            message = "The file was edited; \(operation) stopped"
        } else {
            message = "\(operation) failed: \(error)"
        }
        item?.host?.showStatus(message)
        NSSound.beep()
    }
}
