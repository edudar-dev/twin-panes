import CoreText
import Foundation

extension ShapedTextLine {
    /// Where the caret before the character at `unit` is drawn, from the line's origin.
    func caretX(forUnit unit: Int) -> CGFloat {
        CGFloat(CTLineGetOffsetForStringIndex(line, unit, nil))
    }
}
