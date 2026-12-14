import CoreGraphics

/// What is selected in file bytes (D77, docs/spec/editors.md#read-only-large-text-viewer): where it began and where it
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

    /// What a drag that began on `origin` (a caret, a word or a row) selects once it has
    /// reached `target` (that of the same kind under the pointer): both whole, with the
    /// head on the side the pointer went.
    static func spanning(origin: Range<UInt64>, to target: Range<UInt64>) -> VirtualTextSelection {
        if target.lowerBound < origin.lowerBound {
            return VirtualTextSelection(anchor: origin.upperBound, head: target.lowerBound)
        }
        return VirtualTextSelection(anchor: origin.lowerBound, head: target.upperBound)
    }
}

/// How far a click or drag selects around the byte under the pointer.
enum VirtualTextGranularity: Sendable {
    case character, word, row

    /// What the `count`th click in a row selects.
    init(clickCount count: Int) {
        switch count {
        case ...1: self = .character
        case 2: self = .word
        default: self = .row
        }
    }
}

/// A drag in progress: what it began on, and how much it selects at a time.
struct VirtualTextDragState: Equatable, Sendable {
    let origin: Range<UInt64>
    let granularity: VirtualTextGranularity
    /// In the view's coordinates, for the autoscroll to go on from.
    var lastPoint: CGPoint
}
