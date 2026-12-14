import TwinPanesCore

/// What `draw(_:)` colors a range of a row by; lines are shaped with the role, not a color,
/// so an appearance change is only a redraw (D77, docs/spec/editors.md#read-only-large-text-viewer).
enum VirtualTextColorRole: Hashable, Sendable {
    /// A `U+FFFD` standing for undecodable bytes (`TextPlaceholder`), drawn tinted.
    case placeholder
    case syntax(SyntaxTokenKind)
}

/// A colored range of a row, in UTF-16 units of its text.
struct VirtualTextSpan: Equatable, Sendable {
    let units: Range<Int>
    let role: VirtualTextColorRole
}

/// What the line-number gutter says beside a row (D77, docs/spec/editors.md#read-only-large-text-viewer).
enum VirtualTextRowLabel: Equatable, Sendable {
    /// The row begins this line, counted from 1.
    case line(UInt64)
    /// A later row of a hard-split line.
    case continuation
    /// A row cut without the index, whose line is not known.
    case pending
}

/// One visual row of the virtualized text surface, decoded and not yet shaped.
struct VirtualTextRow: Equatable, Sendable {
    /// The content's name for the row, stable while its text is: what its shaped line is
    /// cached under.
    let id: UInt64
    let text: String
    /// Where two overlap the later one wins.
    var spans: [VirtualTextSpan]
    /// Not part of the shaped line: rows of one `id` may differ in it.
    let label: VirtualTextRowLabel
    /// What to mark behind the text, such as Find All's matches, in UTF-16 units of it, in
    /// any order. Rows of one `id` may differ in it too.
    var highlights: [Range<Int>] = []
    /// The file byte each UTF-16 boundary of `text` lies at: one more entry than it has
    /// units, ascending, the last being where the row ends. A boundary inside a surrogate
    /// pair holds the pair's start, and a placeholder's one `U+FFFD` spans all the bytes it
    /// stands for. Empty where the content cannot say, which leaves the row unselectable
    /// (D77, docs/spec/editors.md#read-only-large-text-viewer). Like `highlights`, not part of the shaped line.
    var byteOffsets: [UInt64] = []
}
