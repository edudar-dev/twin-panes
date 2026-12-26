import AppKit
import CoreText
import TwinPanesCore

extension HexView {
    public override func draw(_ dirtyRect: NSRect) {
        let step = StepTiming.start("draw hex")
        defer { step?.end() }
        colors.background.setFill()
        dirtyRect.intersection(bounds).fill()

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let contentRect = NSRect(
            x: 0, y: 0, width: max(0, bounds.width - reservedScrollerWidth),
            height: max(0, bounds.height - horizontalScrollerHeight))
        context.saveGState()
        context.clip(to: contentRect)
        defer { context.restoreGState() }

        let rows = position.visibleRows
        let first = layout.rowStart(rows.lowerBound)
        let end = min(layout.length, layout.rowStart(rows.upperBound))
        let encoding = options.textEncoding
        let boundaryContext = UInt64(encoding.boundaryContextBytes)
        let windowFirst = first >= boundaryContext ? first - boundaryContext : 0
        let windowEnd = min(layout.length, end + boundaryContext)
        // Only cache hits here: drawing never waits on disk (docs/spec/storage.md#byte-access-and-caching). Anything shorter
        // than asked for (a file that got shorter) counts as not there.
        let visible =
            windowFirst < windowEnd
            ? dataSource?.cachedBytes(windowFirst..<windowEnd).flatMap {
                $0.count == Int(windowEnd - windowFirst) ? $0 : nil
            }
            : Data()
        if visible == nil { requestPrefetch(rows) }
        let modified = first < end ? dataSource?.modifiedRanges(in: first..<end) ?? [] : []

        let isFocused = window?.firstResponder === self && window?.isKeyWindow == true
        // Pre-sized buffers shared across all visible rows for Core Text drawing.
        let maxDataGlyphs = layout.bytesPerRow * 3
        var offsetGlyphs: [CGGlyph] = []
        var offsetPositions: [CGPoint] = []
        offsetGlyphs.reserveCapacity(layout.offsetCells)
        offsetPositions.reserveCapacity(layout.offsetCells)
        var dataGlyphs: [CGGlyph] = []
        var dataPositions: [CGPoint] = []
        dataGlyphs.reserveCapacity(maxDataGlyphs)
        dataPositions.reserveCapacity(maxDataGlyphs)
        var invalidGlyphs: [CGGlyph] = []
        var invalidPositions: [CGPoint] = []
        var fallbackLines: [(CTLine, Double)] = []
        var invalidLines: [(CTLine, Double)] = []

        for (index, row) in rows.enumerated() {
            let y = inset.top + Double(index) * rowHeight - position.topRowInset
            let start = layout.rowStart(row)
            let rowEnd = min(layout.length, start + UInt64(layout.bytesPerRow))
            let rowWindowStart = start >= boundaryContext ? start - boundaryContext : 0
            let rowWindowEnd = min(layout.length, rowEnd + boundaryContext)
            let rowContext: (bytes: Data, windowStart: UInt64)?
            if let visible {
                // Relative to `startIndex`: a data source may answer with a slice.
                let from = visible.startIndex + Int(rowWindowStart - windowFirst)
                let to = visible.startIndex + Int(rowWindowEnd - windowFirst)
                rowContext =
                    from <= to ? (visible[from..<to], rowWindowStart) : (Data(), rowWindowStart)
            } else if start < rowEnd {
                if let loaded = dataSource?.cachedBytes(rowWindowStart..<rowWindowEnd),
                    loaded.count == Int(rowWindowEnd - rowWindowStart)
                {
                    rowContext = (loaded, rowWindowStart)
                } else if let loaded = dataSource?.cachedBytes(start..<rowEnd),
                    loaded.count == Int(rowEnd - start)
                {
                    rowContext = (loaded, start)
                } else {
                    rowContext = nil
                }
            } else {
                rowContext = (Data(), start)
            }
            drawSelection(row: row, y: y, focused: isFocused, modified: modified)
            drawRow(
                row: row, rowContext: rowContext, rowRange: start..<rowEnd, y: y, in: context,
                offsetGlyphs: &offsetGlyphs, offsetPositions: &offsetPositions,
                dataGlyphs: &dataGlyphs, dataPositions: &dataPositions,
                invalidGlyphs: &invalidGlyphs, invalidPositions: &invalidPositions,
                fallbackLines: &fallbackLines, invalidLines: &invalidLines)
        }
    }

    private func x(cell: Int) -> Double { inset.left + Double(cell) * charWidth - horizontalOffset }

    private func drawSelection(
        row: UInt64, y: Double, focused: Bool, modified: [Range<UInt64>]
    ) {
        guard layout.length > 0 || isInsertMode else { return }
        let rowRange = layout.rowStart(row)..<(layout.rowStart(row) + UInt64(layout.bytesPerRow))
        // Changed bytes, under the find highlights and the selection.
        colors.modifiedBytes.withAlphaComponent(0.2).setFill()
        var change = modified.partitioningIndex { $0.upperBound > rowRange.lowerBound }
        while change < modified.count, modified[change].lowerBound < rowRange.upperBound {
            fill(modified[change].clamped(to: rowRange), in: rowRange, y: y)
            change += 1
        }
        // Opaque, so that its text color reads on it in every theme and appearance.
        colors.findHighlight.setFill()
        for match in matches(in: rowRange) {
            fill(match, in: rowRange, y: y)
        }
        let fill = focused ? colors.selection : colors.unfocusedSelection
        fill.setFill()
        self.fill(selection.range.clamped(to: rowRange), in: rowRange, y: y)
        guard rowRange.contains(selection.cursor) else { return }
        let index = Int(selection.cursor - rowRange.lowerBound)
        // Half-way through typing a byte, the box shrinks to the low digit still to come.
        let halfTyped = pendingNibble == selection.cursor
        if isInsertMode, !halfTyped { return drawInsertionBars(at: index, y: y) }
        // Cursor: an outline in the active column, a lighter one in the other.
        let hexBox = NSRect(
            x: x(cell: layout.hexCell(index) + (halfTyped ? 1 : 0)) - (halfTyped ? 1 : 2), y: y,
            width: (halfTyped ? 1 : 2) * charWidth + (halfTyped ? 2 : 4), height: rowHeight)
        let textBox = NSRect(
            x: x(cell: layout.textCell(index)), y: y, width: charWidth, height: rowHeight)
        for (box, active) in [(hexBox, activeColumn == .hex), (textBox, activeColumn == .text)] {
            (active ? colors.accent : NSColor.tertiaryLabelColor).setStroke()
            let path = NSBezierPath(rect: box.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = active ? 1.5 : 1
            path.stroke()
        }
    }

    /// The insert-mode cursor: a bar before byte `index` of the row, bold in the active
    /// column and light in the other.
    private func drawInsertionBars(at index: Int, y: Double) {
        // The byte before this one in the file is on its right in a reversed group.
        let hexX =
            layout.options.reversesGroups
            ? x(cell: layout.hexCell(index) + 2) : x(cell: layout.hexCell(index)) - 2
        let textX = x(cell: layout.textCell(index)) - 1
        for (barX, active) in [(hexX, activeColumn == .hex), (textX, activeColumn == .text)] {
            (active ? colors.accent : NSColor.tertiaryLabelColor).setFill()
            NSRect(x: barX, y: y, width: active ? 2 : 1, height: rowHeight).fill()
        }
    }

    /// The find matches within `rowRange`, in order, with adjacent ones joined so that
    /// their cell rects don't overlap.
    private func matches(in rowRange: Range<UInt64>) -> [Range<UInt64>] {
        var matches: [Range<UInt64>] = []
        var index = highlights.partitioningIndex { $0.upperBound > rowRange.lowerBound }
        while index < highlights.count, highlights[index].lowerBound < rowRange.upperBound {
            let match = highlights[index].clamped(to: rowRange)
            if let last = matches.last, last.upperBound == match.lowerBound {
                matches[matches.count - 1] = last.lowerBound..<match.upperBound
            } else {
                matches.append(match)
            }
            index += 1
        }
        return matches
    }

    /// Where the find highlight shows in the row: the matches less the selection, which is
    /// drawn over them. Cut as rects, not byte ranges, since a selected hex span is filled a
    /// little past its cells.
    private func highlightedRects(in rowRange: Range<UInt64>, y: Double) -> [NSRect] {
        let selected = cellRects(selection.range.clamped(to: rowRange), in: rowRange, y: y)
        let matched = matches(in: rowRange).flatMap { cellRects($0, in: rowRange, y: y) }
        return selected.reduce(matched) { shown, hole in
            shown.flatMap { rect in
                guard rect.intersects(hole) else { return [rect] }
                return [(rect.minX, hole.minX), (hole.maxX, rect.maxX)]
                    .filter { $0.0 < $0.1 }
                    .map { NSRect(x: $0.0, y: y, width: $0.1 - $0.0, height: rowHeight) }
            }
        }
    }

    /// The hex and text cells of `range`, which lies within the row `rowRange`.
    private func cellRects(
        _ range: Range<UInt64>, in rowRange: Range<UInt64>, y: Double
    )
        -> [NSRect]
    {
        guard !range.isEmpty else { return [] }
        let a = Int(range.lowerBound - rowRange.lowerBound)
        let b = Int(range.upperBound - rowRange.lowerBound)
        var rects = layout.hexSpans(a..<b).map { span in
            NSRect(
                x: x(cell: span.lowerBound) - 2, y: y,
                width: Double(span.count) * charWidth + 4, height: rowHeight)
        }
        rects.append(
            NSRect(
                x: x(cell: layout.textCell(a)), y: y,
                width: Double(b - a) * charWidth, height: rowHeight))
        return rects
    }

    /// Fills the hex and text cells of `range`, which lies within the row `rowRange`.
    private func fill(_ range: Range<UInt64>, in rowRange: Range<UInt64>, y: Double) {
        for rect in cellRects(range, in: rowRange, y: y) {
            rect.fill()
        }
    }

    private func drawRow(
        row: UInt64, rowContext: (bytes: Data, windowStart: UInt64)?, rowRange: Range<UInt64>,
        y: Double, in context: CGContext,
        offsetGlyphs: inout [CGGlyph], offsetPositions: inout [CGPoint],
        dataGlyphs: inout [CGGlyph], dataPositions: inout [CGPoint],
        invalidGlyphs: inout [CGGlyph], invalidPositions: inout [CGPoint],
        fallbackLines: inout [(CTLine, Double)], invalidLines: inout [(CTLine, Double)]
    ) {
        let baselineY = y + glyphTable.baselineOffset

        // Offset gutter.
        offsetGlyphs.removeAll(keepingCapacity: true)
        offsetPositions.removeAll(keepingCapacity: true)
        let label = layout.offsetLabel(layout.rowStart(row))
        for (cell, byte) in label.utf8.enumerated() {
            offsetGlyphs.append(glyphTable.glyph(for: byte))
            offsetPositions.append(CGPoint(x: x(cell: cell), y: 0))
        }
        context.setFillColor(colors.gutterText.cgColor)
        drawGlyphs(offsetGlyphs, at: offsetPositions, baseline: baselineY, in: context)

        let count = Int(rowRange.count)
        guard count > 0 else { return }

        // Hex and text columns in Core Text draw calls.
        dataGlyphs.removeAll(keepingCapacity: true)
        dataPositions.removeAll(keepingCapacity: true)
        invalidGlyphs.removeAll(keepingCapacity: true)
        invalidPositions.removeAll(keepingCapacity: true)
        fallbackLines.removeAll(keepingCapacity: true)
        invalidLines.removeAll(keepingCapacity: true)
        let encoding = options.textEncoding

        if let rowContext {
            let bytes = rowContext.bytes
            let rowByteOffset = Int(rowRange.lowerBound - rowContext.windowStart)
            let decodedCells: [HexTextDecoder.Cell]? =
                encoding.isSingleByte
                ? nil
                : HexTextDecoder.decodeRow(
                    bytes: bytes, windowStart: rowContext.windowStart, rowRange: rowRange,
                    encoding: encoding)
            for index in 0..<count {
                let hexCell = layout.hexCell(index)
                let textCell = layout.textCell(index)
                let byte = bytes[bytes.startIndex + rowByteOffset + index]
                dataGlyphs.append(glyphTable.hexDigits[Int(byte >> 4)])
                dataPositions.append(CGPoint(x: x(cell: hexCell), y: 0))
                dataGlyphs.append(glyphTable.hexDigits[Int(byte & 0x0F)])
                dataPositions.append(CGPoint(x: x(cell: hexCell + 1), y: 0))
                if let decodedCells {
                    switch decodedCells[index].kind {
                    case .scalar(let scalar):
                        switch glyphTable.glyph(for: scalar) {
                        case .glyph(let g):
                            dataGlyphs.append(g)
                            dataPositions.append(CGPoint(x: x(cell: textCell), y: 0))
                        case .line(let line):
                            fallbackLines.append((line, x(cell: textCell)))
                        }
                    case .nonPrintable:
                        dataGlyphs.append(glyphTable.dot)
                        dataPositions.append(CGPoint(x: x(cell: textCell), y: 0))
                    case .invalid:
                        switch glyphTable.replacement {
                        case .glyph(let g):
                            invalidGlyphs.append(g)
                            invalidPositions.append(CGPoint(x: x(cell: textCell), y: 0))
                        case .line(let line):
                            invalidLines.append((line, x(cell: textCell)))
                        }
                    case .continuation:
                        break
                    }
                } else {
                    dataGlyphs.append(glyphTable.textGlyph(for: byte, encoding: encoding))
                    dataPositions.append(CGPoint(x: x(cell: textCell), y: 0))
                }
            }
        } else {
            let dot = glyphTable.placeholder
            for index in 0..<count {
                let hexCell = layout.hexCell(index)
                let textCell = layout.textCell(index)
                dataGlyphs.append(dot)
                dataPositions.append(CGPoint(x: x(cell: hexCell), y: 0))
                dataGlyphs.append(dot)
                dataPositions.append(CGPoint(x: x(cell: hexCell + 1), y: 0))
                dataGlyphs.append(dot)
                dataPositions.append(CGPoint(x: x(cell: textCell), y: 0))
            }
        }
        let color = rowContext == nil ? NSColor.tertiaryLabelColor : colors.hexText
        // Lines of fallback glyphs take the context's fill color, like the glyphs.
        func drawData(_ color: NSColor, invalid invalidColor: NSColor) {
            context.setFillColor(color.cgColor)
            drawGlyphs(dataGlyphs, at: dataPositions, baseline: baselineY, in: context)
            if !fallbackLines.isEmpty {
                drawLines(fallbackLines, baseline: baselineY, in: context)
            }
            if !invalidGlyphs.isEmpty || !invalidLines.isEmpty {
                context.setFillColor(invalidColor.cgColor)
                if !invalidGlyphs.isEmpty {
                    drawGlyphs(
                        invalidGlyphs, at: invalidPositions, baseline: baselineY, in: context)
                }
                if !invalidLines.isEmpty {
                    drawLines(invalidLines, baseline: baselineY, in: context)
                }
            }
        }
        let highlighted = highlightedRects(in: rowRange, y: y)
        guard !highlighted.isEmpty else {
            return drawData(color, invalid: colors.gutterText)
        }
        // Drawn twice, outside the highlight and inside it, so that a glyph reaching
        // across its edge changes color exactly there.
        context.saveGState()
        context.addRect(bounds)
        context.addRects(highlighted)
        context.clip(using: .evenOdd)
        drawData(color, invalid: colors.gutterText)
        context.restoreGState()
        context.saveGState()
        context.clip(to: highlighted)
        drawData(colors.findHighlightText, invalid: colors.findHighlightText)
        context.restoreGState()
    }

    private func drawLines(
        _ lines: [(CTLine, Double)], baseline: Double, in context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: baseline)
        context.scaleBy(x: 1, y: -1)
        for (line, x) in lines {
            context.textPosition = CGPoint(x: x, y: 0)
            CTLineDraw(line, context)
        }
    }

    /// Draws glyphs whose positions are x offsets on one baseline at `baseline` (view
    /// coordinates). The view is flipped, so the CTM is flipped back around the baseline
    /// and the text matrix stays identity: then the positions mean the same whether Core
    /// Text applies the text matrix to them or not (macOS 27.2 does; a flipped text matrix
    /// put every glyph above the view, so nothing showed).
    private func drawGlyphs(
        _ glyphs: [CGGlyph], at positions: [CGPoint], baseline: Double, in context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: baseline)
        context.scaleBy(x: 1, y: -1)
        CTFontDrawGlyphs(glyphTable.ctFont, glyphs, positions, glyphs.count, context)
    }

    /// Asks the data source for the visible rows plus one screen above and below.
    func requestPrefetch(_ rows: Range<UInt64>) {
        guard let dataSource else { return }
        let context = UInt64(options.textEncoding.boundaryContextBytes)
        let rowFirst = layout.rowStart(rows.lowerBound)
        let rowEnd = min(layout.length, layout.rowStart(rows.upperBound))
        let visibleStart = rowFirst >= context ? rowFirst - context : 0
        let visibleEnd = min(layout.length, rowEnd + context)
        let visible = visibleStart..<visibleEnd
        let margin = max(UInt64(rows.count), 1)
        let from = rows.lowerBound >= margin ? rows.lowerBound - margin : 0
        let to = min(layout.rowCount, rows.upperBound + margin)
        let rangeStart = min(visibleStart, layout.rowStart(from))
        let rangeEnd = max(visibleEnd, min(layout.length, layout.rowStart(to)))
        let range = rangeStart..<rangeEnd
        let covered =
            pendingPrefetch.map {
                $0.lowerBound <= visible.lowerBound && visible.upperBound <= $0.upperBound
            } ?? false
        guard !range.isEmpty, range != failedPrefetch, !covered else { return }
        pendingPrefetch = range
        dataSource.prefetch(range) { [weak self] error in
            guard let self else { return }
            if self.pendingPrefetch == range { self.pendingPrefetch = nil }
            if let error {
                // Placeholders stay; no redraw, which would only ask again.
                self.failedPrefetch = range
                self.delegate?.hexView(self, didFailToRead: error)
            } else {
                self.failedPrefetch = nil
                self.needsDisplay = true
                self.delegate?.hexViewDidLoadBytes(self)
            }
        }
    }
}

extension Array where Element == Range<UInt64> {
    /// The first index whose element satisfies `predicate`, for a predicate that is false
    /// for a prefix of the array and true for the rest (binary search over sorted ranges,
    /// such as `HexView.highlights`).
    public func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if predicate(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
