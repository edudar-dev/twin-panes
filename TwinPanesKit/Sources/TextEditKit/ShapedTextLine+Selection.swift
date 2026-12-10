import CoreText
import Foundation

extension ShapedTextLine {
    /// Where the caret before the character at `unit` is drawn, from the line's origin.
    func caretX(forUnit unit: Int) -> CGFloat {
        CGFloat(CTLineGetOffsetForStringIndex(line, unit, nil))
    }

    /// The character start among the first `limit` units of `text` that lies nearest to
    /// `x`, from the line's origin: a click on the right half of a character is after it.
    func caretUnit(nearestToX x: CGFloat, in text: String, limit: Int) -> Int {
        let string = text as NSString
        let end = min(limit, string.length)
        guard end > 0 else { return 0 }
        let found = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        guard found != kCFNotFound, found < end else { return end }
        let cluster = string.rangeOfComposedCharacterSequence(at: found)
        let candidates = [cluster.location, min(NSMaxRange(cluster), end)]
        return candidates.min { abs(caretX(forUnit: $0) - x) < abs(caretX(forUnit: $1) - x) }
            ?? found
    }

    /// The start of the character whose extent contains `x`, from the line's origin, among
    /// the first `limit` units of `text`: what a double-click on it means. Extents come from
    /// the caret offsets at both edges of each character, so right-to-left runs and
    /// direction boundaries are right; an `x` outside every character takes the nearest.
    func characterUnit(atX x: CGFloat, in text: String, limit: Int) -> Int {
        let string = text as NSString
        let end = min(limit, string.length)
        guard end > 0 else { return 0 }
        var edges: [Int: ClosedRange<CGFloat>] = [:]
        CTLineEnumerateCaretOffsets(line) { offset, index, _, _ in
            guard index < end else { return }
            let start = string.rangeOfComposedCharacterSequence(at: index).location
            let caret = CGFloat(offset)
            let known = edges[start] ?? caret...caret
            edges[start] = min(known.lowerBound, caret)...max(known.upperBound, caret)
        }
        let distance = { (extent: ClosedRange<CGFloat>) in
            max(extent.lowerBound - x, x - extent.upperBound, 0)
        }
        // A tie between neighbours at their shared edge goes to the left one.
        let nearest = edges.min {
            (distance($0.value), $0.value.lowerBound) < (distance($1.value), $1.value.lowerBound)
        }
        return nearest?.key ?? 0
    }
}
