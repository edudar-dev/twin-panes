import AppKit
import TextEditKit
import TwinPanesCore

/// The read-only viewer Text mode shows for a file too large to edit (D75, docs/spec/editors.md#read-only-large-text-viewer).
extension EditorItem {
    /// The viewer, while it is what shows the text.
    var largeText: LargeTextViewController? {
        viewerReason == nil ? nil : controller.largeTextController
    }

    /// Has the viewer read `target`, unless it reads those bytes already: a read blanks it.
    func showInViewer(_ target: ShownText) {
        // Indexing a hidden file would be work for nothing; Text asks again.
        guard mode.usesTextSurface, let largeText else { return }
        largeText.followsEnd = isFollowing
        if viewerText?.holdsSameBytes(as: target) != true {
            let version = LargeTextVersion(
                snapshot: target.snapshot, buffer: target.buffer,
                outsideRewrites: target.outsideRewrites)
            let recorded = recordedEncodings.detection(of: target.snapshot.tree, in: target.buffer)
            largeText.read(version, as: recorded?.encoding ?? encodingOverride)
            viewerText = target
        }
        if let place = pendingViewerPlace {
            pendingViewerPlace = nil
            pendingTextSelection = nil
            largeText.place = place
        } else {
            applyPendingViewerSelection()
        }
    }

    /// A selection that differs from the viewer's, made in Hex, is brought to the top.
    func applyPendingViewerSelection() {
        guard let bytes = pendingTextSelection, let largeText else { return }
        pendingTextSelection = nil
        guard bytes != largeText.place.selectedBytes else { return }
        largeText.place = LargeTextPlace(selectedBytes: bytes, topByte: bytes.lowerBound)
    }

    /// The viewer's selection, or nil while it doesn't read the session's current bytes.
    var selectedBytesInViewer: Range<UInt64>? {
        viewerText?.holdsSameBytes(as: currentVersion) == true
            ? largeText?.place.selectedBytes : nil
    }

    func stopViewer() {
        controller.largeTextController?.stop()
        viewerText = nil
    }

    /// The viewer status, including failures, in display order.
    static func statusParts(of status: LargeTextStatus) -> [String] {
        var parts: [String] = []
        switch status.position {
        case .pending: parts.append("Line ~, Column ~")
        case .known(let line, let column, let truncated):
            let qualifier = truncated ? "at least " : ""
            parts.append("Line \(line.formatted()), Column \(qualifier)\(column.formatted())")
        case nil: break
        }
        if let selection = status.selection {
            var description = "Selected \(selection.byteCount.formatted()) bytes"
            if let count = selection.characterCount {
                let qualifier = selection.isCharacterCountTruncated ? "at least " : ""
                let noun = count == 1 ? "character" : "characters"
                description += " (\(qualifier)\(count.formatted()) \(noun))"
            }
            parts.append(description)
        }
        if let encoding = status.encoding { parts.append(TextStatus.name(of: encoding)) }
        if let endings = status.lineEndings { parts.append(TextStatus.name(of: endings)) }
        if let line = status.awaitedLine {
            let progress =
                status.indexingFraction.map {
                    " (indexing \(Int(($0 * 100).rounded()))%)"
                } ?? ""
            parts.append("Going to line \(line.formatted())…\(progress)")
        } else if let fraction = status.indexingFraction {
            parts.append("Indexing lines… \(Int((fraction * 100).rounded()))%")
        }
        if let failure = status.readFailure { parts.append("Couldn't read: \(failure)") }
        switch status.copyRefusal {
        case .tooLarge(let selected, let limit):
            parts.append(
                "Selection too large to copy (\(byteCount(selected)); the limit is "
                    + "\(byteCount(limit)))")
        case .failed(let message): parts.append("Copy failed: \(message)")
        case nil: break
        }
        return parts
    }
}
