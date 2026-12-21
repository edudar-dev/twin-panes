import TwinPanesCore

/// How an editor tab shows its file (D69, docs/spec/editors.md#editor-item-and-mode-routing):
/// as text or bytes in the hex view.
public enum EditorMode: String, Codable, Sendable {
    case text
    case hex
}

extension EditorMode {
    /// The maximum file size that receives viewport syntax coloring in editable Text mode
    /// (both Markdown source and structured formats).
    static let syntaxHighlightByteLimit: UInt64 = 3 * 1024 * 1024
    /// The maximum file size that can use Markdown source highlighting and live preview.
    static let markdownByteLimit: UInt64 = syntaxHighlightByteLimit

    var usesTextSurface: Bool { self == .text }

    /// Whether a file of `byteCount` bytes may be decoded for the text mode at all.
    static func mayLoadText(
        byteCount: UInt64, limit: UInt64 = TextModeLimits.fileByteCount
    ) -> Bool {
        byteCount <= limit
    }

    /// Recognized text and Markdown files open in Text mode (#130).
    static func defaultMode(
        isTextType: Bool, isMarkdownType: Bool = false, byteCount: UInt64 = 0
    ) -> EditorMode {
        (isTextType || isMarkdownType) ? .text : .hex
    }
}
