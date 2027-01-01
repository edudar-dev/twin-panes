import AppKit
import TwinPanesCore

extension HexEditorViewController {
    private static let checksumQueue = DispatchQueue(
        label: "TwinPanes.selectionChecksum", qos: .userInitiated)

    /// Prefetches can refresh the inspector without changing its selection.
    func updateChecksumSelection() {
        guard let panel = builtInspector else { return }
        let selection = hexView.selection
        let span = selection.range
        guard isInspectorShown, let item, !selection.isCursorOnly, !span.isEmpty else {
            cancelChecksum()
            checksumSelection = nil
            panel.showChecksumRange(nil)
            return
        }
        if let current = checksumSelection, current.span == span,
            current.revision == item.contentRevision
        {
            return
        }
        cancelChecksum()
        checksumSelection = (span, item.contentRevision)
        let first = EditorItem.hex(span.lowerBound)
        let last = EditorItem.hex(span.upperBound - 1)
        panel.showChecksumRange("\(first)–\(last)")
    }

    private func cancelChecksum() {
        checksumTask?.cancel()
        checksumTask = nil
    }

    @objc func toggleChecksum(_ sender: Any?) {
        guard let panel = builtInspector, let item, let selection = checksumSelection else {
            return
        }
        if checksumTask != nil {
            cancelChecksum()
            panel.showChecksum("")
            return
        }
        let updates = Self.checksumUpdates(item.snapshot, span: selection.span)
        panel.showChecksumProgress(0)
        checksumTask = Task { [weak self] in
            for await update in updates {
                guard let self, !Task.isCancelled, self.item?.contentRevision == selection.revision,
                    self.hexView.selection.range == selection.span, self.isInspectorShown
                else { return }
                switch update {
                case .progress(let percent): panel.showChecksumProgress(percent)
                case .result(let value):
                    panel.showChecksum(value)
                    self.checksumTask = nil
                }
            }
        }
    }

    private enum Update: Sendable {
        case progress(Int)
        case result(String)
    }

    /// Keep just the most recent update even while the main actor is busy. Cancelling
    /// the consumer terminates the stream and stops the worker at the next chunk.
    private static func checksumUpdates(
        _ snapshot: EditSnapshot, span: Range<UInt64>
    ) -> AsyncStream<Update> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            checksumQueue.async {
                defer { continuation.finish() }
                do {
                    let crc = try SelectionChecksum.calculate(snapshot, range: span) { consumed in
                        let length = span.upperBound - span.lowerBound
                        let percent = Int(Double(consumed) / Double(length) * 100)
                        if case .terminated = continuation.yield(.progress(percent)) {
                            return false
                        }
                        return true
                    }
                    continuation.yield(.result(String(format: "%08X", crc)))
                } catch SelectionChecksum.Failure.cancelled {
                    return
                } catch {
                    continuation.yield(.result("Read failed"))
                }
            }
        }
    }
}
