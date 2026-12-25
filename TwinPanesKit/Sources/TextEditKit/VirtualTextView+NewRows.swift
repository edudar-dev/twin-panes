import AppKit

extension VirtualTextView: NewRowSurface {
    var markHost: NSView { self }

    var visibleOffsets: Range<UInt64>? {
        let shown = (viewport?.visibleRows ?? []).enumerated().compactMap { index, row in
            rowTop(index) < textRect.maxY ? row?.bytes : nil
        }
        guard let first = shown.first, let last = shown.last else { return nil }
        return first.lowerBound..<last.upperBound
    }

    func markFrame(of rows: Range<UInt64>, in visible: Range<UInt64>) -> NSRect? {
        let frames = (viewport?.visibleRows ?? []).enumerated().compactMap {
            index, row -> NSRect? in
            guard let row, let bytes = row.bytes, bytes.overlaps(rows) else { return nil }
            // A row that gained only its line break was there before.
            let contentEnd =
                row.byteOffsets.indices.contains(row.contentUnitCount)
                ? row.byteOffsets[row.contentUnitCount] : bytes.upperBound
            guard bytes.lowerBound >= rows.lowerBound || contentEnd > rows.lowerBound
            else { return nil }
            return NSRect(
                x: textRect.minX, y: rowTop(index), width: textRect.width, height: rowHeight)
        }
        guard let first = frames.first else { return nil }
        let frame = frames.dropFirst().reduce(first) { $0.union($1) }.intersection(textRect)
        return frame.isEmpty ? nil : frame
    }

    func addMarks(_ overlay: NSView) { addSubview(overlay, positioned: .below, relativeTo: nil) }
}
