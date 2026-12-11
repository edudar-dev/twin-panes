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

    /// Text-typed files open in Text; other files start in Hex.
    static func defaultMode(isTextType: Bool) -> EditorMode {
        isTextType ? .text : .hex
    }
}
