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
    /// the first `limit` units of `text`: what a double-click on it means. The line reports
    /// the nearest caret boundary, which is after the character on its right half.
    func characterUnit(atX x: CGFloat, in text: String, limit: Int) -> Int {
        let string = text as NSString
        let end = min(limit, string.length)
        guard end > 0 else { return 0 }
        let found = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        var boundary = found == kCFNotFound ? 0 : min(found, end)
        if boundary > 0, boundary == end || caretX(forUnit: boundary) > x {
            boundary = string.rangeOfComposedCharacterSequence(at: boundary - 1).location
        }
        return min(boundary, string.rangeOfComposedCharacterSequence(at: end - 1).location)
    }
}
