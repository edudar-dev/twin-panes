import TwinPanesCore

/// What the large-text viewer has for the status line (D75, docs/spec/editors.md#read-only-large-text-viewer), as values
/// for the host to word. All but `awaitedLine` are nil until the text has been read.
public struct LargeTextStatus: Equatable, Sendable {
    /// Where the caret is, or where the selection begins.
    public enum Position: Equatable, Sendable {
        /// Past what is indexed, so its line is not known (shown as `~`).
        case pending
        /// Both counted from 1, the column in characters. A truncated column is of a line
        /// too long to count to the caret, so the real one is at least `column`.
        case known(line: UInt64, column: Int, isColumnTruncated: Bool)
    }

    /// A non-empty selection.
    public struct Selection: Equatable, Sendable {
        public var byteCount: UInt64
        /// Nil until counted.
        public var characterCount: Int?
        /// Whether only the selection's start was counted, so there are more characters.
        public var isCharacterCountTruncated: Bool

        public init(
            byteCount: UInt64, characterCount: Int? = nil, isCharacterCountTruncated: Bool = false
        ) {
            self.byteCount = byteCount
            self.characterCount = characterCount
            self.isCharacterCountTruncated = isCharacterCountTruncated
        }
    }

    public var position: Position?
    public var selection: Selection?
    /// The share of the text indexed, 0 to 1; nil once indexing has ended.
    public var indexingFraction: Double?
    /// The line Go to Line waits for the index to find, to be worded with
    /// `indexingFraction`, which is nil while the text is still being opened.
    public var awaitedLine: Int?
    public var encoding: TextEncoding?
    /// Of the lines indexed so far; nil while none has shown an ending.
    public var lineEndings: LineEndingCounts?
    /// Why the file couldn't be read, until it is read again.
    public var readFailure: String?
    /// Why the last Copy put nothing on the pasteboard, until the selection changes.
    public var copyRefusal: VirtualTextCopyRefusal?

    public init() {}
}
