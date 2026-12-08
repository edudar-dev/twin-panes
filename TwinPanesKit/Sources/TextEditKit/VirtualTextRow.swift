import TwinPanesCore

/// What `draw(_:)` colors a range of a row by; lines are shaped with the role, not a color,
/// so an appearance change is only a redraw (`docs/plans/M9b.md`, D-f).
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

/// One visual row of the virtualized text surface, decoded and not yet shaped.
struct VirtualTextRow: Equatable, Sendable {
    /// The content's name for the row, stable while its text is: what its shaped line is
    /// cached under.
    let id: UInt64
    let text: String
    /// Where two overlap the later one wins.
    let spans: [VirtualTextSpan]
}
