/// What is selected in file bytes (`docs/plans/M9b.md`, D-h): where it began and where it
/// now ends, which may be before it. Both are file bytes, kept as given and only cut to
/// the text, so either may fall inside a character; painting rounds them out to character
/// boundaries. No row is needed to hold it, so `⌘A` and the carry between Text and Hex
/// cost nothing.
struct VirtualTextSelection: Equatable, Sendable {
    let anchor: UInt64
    let head: UInt64

    static func caret(at byte: UInt64) -> VirtualTextSelection {
        VirtualTextSelection(anchor: byte, head: byte)
    }

    var range: Range<UInt64> { min(anchor, head)..<max(anchor, head) }
    var isCaret: Bool { anchor == head }

    /// The selection with both ends inside `bounds`.
    func clamped(to bounds: Range<UInt64>) -> VirtualTextSelection {
        func clamp(_ byte: UInt64) -> UInt64 {
            min(max(byte, bounds.lowerBound), bounds.upperBound)
        }
        return VirtualTextSelection(anchor: clamp(anchor), head: clamp(head))
    }
}
