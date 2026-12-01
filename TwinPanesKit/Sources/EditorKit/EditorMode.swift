import TwinPanesCore

/// How an editor tab shows its file (docs/plans/M9a.md, D-f): as decoded text, or as
/// bytes in the hex view.
public enum EditorMode: String, Codable, Sendable {
    case text
    case hex
}

extension EditorMode {
    /// Whether a file of `byteCount` bytes may be decoded for the text mode at all.
    static func mayLoadText(byteCount: UInt64) -> Bool {
        byteCount <= TextModeLimits.fileByteCount
    }

    /// The mode a newly opened file starts in (D-f): Text when its type is text, it is
    /// within the size limit and its longest line, known once decoded, is within the line
    /// limit; Hex otherwise.
    static func defaultMode(
        isTextType: Bool, byteCount: UInt64, longestLineByteCount: Int
    ) -> EditorMode {
        let isWithinLimits =
            mayLoadText(byteCount: byteCount)
            && longestLineByteCount <= TextModeLimits.lineByteCount
        return isTextType && isWithinLimits ? .text : .hex
    }
}
