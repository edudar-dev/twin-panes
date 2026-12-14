import TwinPanesCore

/// Where find next/previous goes, as pure functions of the selection and the last match
/// (docs/spec/editors.md#in-file-find-and-replace), so the rules are testable without a window. Offsets are bytes in hex
/// and UTF-16 units in text.
enum FindStepper {
    /// The offset a search starts from. Forward starts at the selection, or just after it
    /// when it is the match find selected last (so "next" moves on); backward finds
    /// matches starting before the selection.
    static func searchStart<Offset: BinaryInteger>(
        _ direction: Searcher.Direction, selected: Range<Offset>, lastMatch: Range<Offset>?
    ) -> Offset {
        direction == .forward && selected == lastMatch
            ? selected.lowerBound + 1 : selected.lowerBound
    }

    /// The index in `ranges` (sorted, from Find All) to select next, wrapping around at
    /// either end; nil when there are none.
    static func index<Offset: BinaryInteger>(
        in ranges: [Range<Offset>], _ direction: Searcher.Direction,
        selected: Range<Offset>, lastMatch: Range<Offset>?
    ) -> Int? {
        guard !ranges.isEmpty else { return nil }
        let start = searchStart(direction, selected: selected, lastMatch: lastMatch)
        let firstAtOrAfter = firstIndex(in: ranges, startingAtOrAfter: start)
        switch direction {
        case .forward:
            return firstAtOrAfter < ranges.count ? firstAtOrAfter : 0
        case .backward:
            return firstAtOrAfter > 0 ? firstAtOrAfter - 1 : ranges.count - 1
        }
    }

    private static func firstIndex<Offset: BinaryInteger>(
        in ranges: [Range<Offset>], startingAtOrAfter start: Offset
    ) -> Int {
        var low = 0
        var high = ranges.count
        while low < high {
            let mid = (low + high) / 2
            if ranges[mid].lowerBound >= start { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
