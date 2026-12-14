import TwinPanesCore

/// How an editor tab shows its file (D69, docs/spec/editors.md#editor-item-and-mode-routing): as Markdown source, plain text,
/// or bytes in the hex view.
public enum EditorMode: String, Codable, Sendable {
    case text
    case hex
    case markdown
}

extension EditorMode {
    /// The maximum file size that can use Markdown source editing.
    static let markdownByteLimit: UInt64 = 3 * 1024 * 1024

    var usesTextSurface: Bool { self != .hex }

    /// Whether a file of `byteCount` bytes may be decoded for the text mode at all.
    static func mayLoadText(byteCount: UInt64) -> Bool {
        byteCount <= TextModeLimits.fileByteCount
    }

    /// Recognized Markdown opens in its source mode within the size budget.
    static func defaultMode(
        isTextType: Bool, isMarkdownType: Bool = false, byteCount: UInt64 = 0
    ) -> EditorMode {
        if isMarkdownType { return byteCount <= markdownByteLimit ? .markdown : .text }
        return isTextType ? .text : .hex
    }
}
