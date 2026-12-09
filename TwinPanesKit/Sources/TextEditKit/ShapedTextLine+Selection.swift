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

    /// The start of the character shown at `x` from the line's origin, among the first
    /// `limit` units of `text`: what a double-click on it means, whichever half it hit.
    func characterUnit(atX x: CGFloat, in text: String, limit: Int) -> Int {
        let end = min(limit, text.utf16.count)
        let found = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        guard end > 0, found != kCFNotFound else { return 0 }
        return min(found, end - 1)
    }
}
