import AppKit

/// How the caret moves for a key.
enum VirtualTextMotion: Equatable, Sendable {
    case left, right

    /// Whether it goes towards the start of the text, and so leaves a selection from its
    /// lower end.
    fileprivate var isBackward: Bool {
        switch self {
        case .left: true
        case .right: false
        }
    }
}

/// Keyboard navigation (`docs/plans/M9b.md`, D-h), through the standard text commands so
/// that the usual bindings work, with Shift to extend.
///
/// Left and right are logical, back and on through the string, so in right-to-left text
/// they go against the arrow: moving visually needs a caret that knows which side of a
/// change of direction it is on, which a byte offset does not say.
///
/// Motions look only at the rows loaded, and beep where they would need others.
extension VirtualTextView {
    private static let revealMargin = 24.0

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    func move(_ motion: VirtualTextMotion, extending: Bool) {
        guard let viewport else { return }
        let rows = viewport.loadedRows
        let target: UInt64?
        if !extending, !selection.isCaret {
            // Only collapses the selection, to a character's edge.
            let edge = motion.isBackward ? selection.range.lowerBound : selection.range.upperBound
            let stops = rows.index(holding: edge).map { rows[$0].caretStops } ?? []
            let snapped =
                motion == .left
                ? stops.last { $0 <= edge } : stops.first { $0 >= edge }
            target = snapped ?? edge
        } else {
            target = destination(of: motion, from: selection.head, in: rows)
        }
        guard let target else { return NSSound.beep() }
        selection =
            extending
            ? VirtualTextSelection(anchor: selection.anchor, head: target) : .caret(at: target)
        reveal(target)
    }

    /// Scrolls just far enough to show the caret `byte`, where a loaded row has it.
    func reveal(_ byte: UInt64) {
        guard let viewport else { return }
        let loaded = viewport.loadedRows
        let visible = viewport.visibleRows
        // A row in view that is loaded, to count the caret's row from.
        guard let index = loaded.index(holding: byte),
            let position = visible.firstIndex(where: { $0 != nil }),
            let known = loaded.firstIndex(where: { $0.id == visible[position]?.id })
        else { return }
        let top = rowTop(index - known + position)
        let bottom = top + rowHeight
        let limit = Double(textRect.height) - inset.bottom
        if top < inset.top {
            viewport.move { $0.scroll(by: top - inset.top) }
        } else if bottom > limit {
            viewport.move { $0.scroll(by: bottom - limit) }
        }
        let row = loaded[index]
        guard let line = viewport.lines.line(for: row.id) else { return }
        let x = Double(line.caretX(forUnit: row.unit(floorOf: byte)))
        let visibleWidth = viewportWidth - inset.left - inset.right
        if x < horizontalOffset {
            scrollHorizontally(to: x - Self.revealMargin)
        } else if x > horizontalOffset + visibleWidth {
            scrollHorizontally(to: x - visibleWidth + Self.revealMargin)
        }
    }

    // MARK: Destinations

    private func destination(
        of motion: VirtualTextMotion, from byte: UInt64, in rows: [VirtualTextRow]
    ) -> UInt64? {
        guard let index = rows.index(holding: byte) else { return nil }
        switch motion {
        case .left: return characterStart(before: byte, at: index, in: rows)
        case .right: return characterEnd(after: byte, at: index, in: rows)
        }
    }

    private func characterStart(
        before byte: UInt64, at index: Int, in rows: [VirtualTextRow]
    ) -> UInt64? {
        for row in rows[...index].reversed() {
            if let stop = row.caretStops.last(where: { $0 < byte }) {
                return stop
            }
        }
        return byte == textBounds.lowerBound ? byte : nil
    }

    private func characterEnd(
        after byte: UInt64, at index: Int, in rows: [VirtualTextRow]
    ) -> UInt64? {
        for row in rows[index...] {
            // Past the last stop is the line break, which leads to the row's end.
            if let stop = row.caretStops.first(where: { $0 > byte }) ?? row.bytes?.upperBound,
                stop > byte
            {
                return stop
            }
        }
        return byte == textBounds.upperBound ? byte : nil
    }

    // MARK: Standard commands

    override func moveLeft(_ sender: Any?) { move(.left, extending: false) }
    override func moveRight(_ sender: Any?) { move(.right, extending: false) }

    override func moveLeftAndModifySelection(_ sender: Any?) { move(.left, extending: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(.right, extending: true) }
}
