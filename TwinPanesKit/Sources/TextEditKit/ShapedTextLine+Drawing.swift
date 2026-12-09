import CoreText

extension ShapedTextLine {
    /// Drawn on each side of what is visible: a combining mark can sit away from where its
    /// place among the glyphs says (`docs/plans/M9b.md`, step 0).
    static let drawingMargin: CGFloat = 64

    /// The glyphs to draw for the part of the row between two x positions, left to right.
    /// No range is empty, which `CTRunDraw` would take to mean the whole run.
    func visibleGlyphs(
        in visible: Range<CGFloat>, margin: CGFloat = drawingMargin
    ) -> [(run: Run, glyphs: Range<Int>)] {
        let lower = visible.lowerBound - margin
        let upper = visible.upperBound + margin
        var chosen: [(run: Run, glyphs: Range<Int>)] = []
        var index = firstIndex(below: runs.count) { runs[$0].xExtent.upperBound > lower }
        while index < runs.count, runs[index].xExtent.lowerBound < upper {
            let run = runs[index]
            let glyphs = run.firstGlyph(atOrAfter: lower)..<run.firstGlyph(atOrAfter: upper)
            if !glyphs.isEmpty { chosen.append((run, glyphs)) }
            index += 1
        }
        return chosen
    }
}

extension ShapedTextLine {
    /// The highlight extents showing between two x positions.
    func visibleHighlights(in visible: Range<CGFloat>) -> ArraySlice<Range<CGFloat>> {
        let first = firstIndex(below: highlightExtents.count) {
            highlightExtents[$0].upperBound > visible.lowerBound
        }
        let end = firstIndex(below: highlightExtents.count) {
            highlightExtents[$0].lowerBound >= visible.upperBound
        }
        return highlightExtents[first..<max(first, end)]
    }
}

extension ShapedTextLine.Run {
    /// Glyphs are stored left to right, in right-to-left runs too.
    fileprivate func firstGlyph(atOrAfter x: CGFloat) -> Int {
        firstIndex(below: CTRunGetGlyphCount(glyphs)) { index in
            var position = CGPoint.zero
            CTRunGetPositions(glyphs, CFRange(location: index, length: 1), &position)
            return position.x >= x
        }
    }
}

/// Binary search for a predicate that is false up to some index and true from it on.
private func firstIndex(below count: Int, where predicate: (Int) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
        let middle = (low + high) / 2
        if predicate(middle) { high = middle } else { low = middle + 1 }
    }
    return low
}
