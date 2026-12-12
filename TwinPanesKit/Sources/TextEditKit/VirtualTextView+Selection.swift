import AppKit

extension VirtualTextView {
    /// Of the text, after any byte order mark: where the selection may reach.
    var textBounds: Range<UInt64> {
        viewport?.scroll.extent.textBytes ?? 0..<0
    }

    /// The selected bytes: what a switch to Hex carries over.
    var selectedBytes: Range<UInt64> { selection.range }

    /// Selects `range`, as carried over from Hex or found by a search, cut to the text. It
    /// does not scroll; `reveal(_:)` does.
    func select(_ range: Range<UInt64>) {
        selection = VirtualTextSelection(anchor: range.lowerBound, head: range.upperBound)
            .clamped(to: textBounds)
    }

    /// The whole text, without reading any of it.
    override func selectAll(_ sender: Any?) {
        onUserNavigation?()
        selection = VirtualTextSelection(anchor: textBounds.lowerBound, head: textBounds.upperBound)
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    func selectionDidChange(from previous: VirtualTextSelection) {
        desiredCaretX = nil
        pendingRevealByte = nil
        isCaretAtRowEnd = false
        guard selection != previous else { return }
        needsDisplay = true
        onSelectionChange?(selection)
    }

    private var isActive: Bool { window?.firstResponder === self && window?.isKeyWindow == true }

    // MARK: Drawing

    /// Past a row's last character, a selection that covers its line break shows a little
    /// more, so that the line break reads as selected.
    private static let lineBreakWidth: CGFloat = 4
    private static let caretWidth = 1.0

    /// Where `row`'s selected part lies from the line's origin: one rectangle where the row
    /// is whole, so that a selection of many rows costs no more than its ends. Where the
    /// selection covers the row's line break, the last rectangle runs a little past the
    /// text, whether the row is selected whole or in part.
    func selectionExtents(of row: VirtualTextRow, in line: ShapedTextLine) -> [Range<CGFloat>] {
        let selected = selection.range
        guard let bytes = row.bytes, !selected.isEmpty, bytes.overlaps(selected) else {
            return []
        }
        let endsInLineBreak = row.text.last?.isNewline == true
        let coversLineBreak =
            selected.upperBound > bytes.upperBound
            || endsInLineBreak && selected.upperBound == bytes.upperBound
        let tail = coversLineBreak ? line.width..<line.width + Self.lineBreakWidth : nil
        if selected.lowerBound <= bytes.lowerBound && selected.upperBound >= bytes.upperBound {
            return [0..<(tail?.upperBound ?? line.width)]
        }
        let units = row.unit(floorOf: selected.lowerBound)..<row.unit(ceilOf: selected.upperBound)
        return ShapedTextLine.extents(of: [units], in: line.line, text: row.text)
            + [tail].compactMap(\.self)
    }

    /// The caret's place in `row` from the line's origin; nil where it is not in this row
    /// or is not to be drawn.
    func caretRect(in row: VirtualTextRow, line: ShapedTextLine, top: Double) -> NSRect? {
        guard selection.isCaret, isActive, let bytes = row.bytes else { return nil }
        let head = selection.head
        let isInside = head >= bytes.lowerBound && head < bytes.upperBound
        let isHere =
            isCaretAtRowEnd
            ? row.isUnbrokenEnd(head)
            : isInside || head == bytes.upperBound && head == textBounds.upperBound
        guard isHere else { return nil }
        return NSRect(
            x: line.caretX(forUnit: row.unit(floorOf: head)), y: top, width: Self.caretWidth,
            height: rowHeight)
    }

    var selectionColor: NSColor {
        isActive ? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor
    }
}
