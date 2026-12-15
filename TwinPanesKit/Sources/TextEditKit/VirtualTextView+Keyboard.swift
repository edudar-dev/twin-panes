import AppKit

/// How the caret moves for a key.
enum VirtualTextMotion: Equatable, Sendable {
    case left, right, wordLeft, wordRight, up, down
    case rowStart, rowEnd, textStart, textEnd, pageUp, pageDown

    /// Whether it goes towards the start of the text, and so leaves a selection from its
    /// lower end.
    fileprivate var isBackward: Bool {
        switch self {
        case .left, .wordLeft, .up, .rowStart, .textStart, .pageUp: true
        case .right, .wordRight, .down, .rowEnd, .textEnd, .pageDown: false
        }
    }
}

private struct CaretTarget {
    let byte: UInt64
    var isRowEnd = false
    var column: CGFloat?
}

/// Keyboard navigation (D77, docs/spec/editors.md#read-only-large-text-viewer), through the standard text commands so
/// that the usual bindings work: Option for words, Command for row and text ends, Shift to
/// extend. Home, End and the page keys move the caret, not only the view.
///
/// Left and right are logical, back and on through the string, so in right-to-left text
/// they go against the arrow: moving visually needs a caret that knows which side of a
/// change of direction it is on, which a byte offset does not say.
///
/// Motions look only at the rows loaded. Scrolled far from the caret, the page keys take it
/// along and the others first bring its row back; else they beep where they need more rows.
extension VirtualTextView {
    private static let revealMargin = 24.0

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    func move(_ motion: VirtualTextMotion, extending: Bool) {
        guard let viewport else { return }
        onUserNavigation?()
        let rows = viewport.loadedRows
        let pageRows = max(1, viewport.scroll.visibleRowCapacity - 1)
        var from = selection.head
        var target: CaretTarget?
        if !extending, !selection.isCaret {
            from = motion.isBackward ? selection.range.lowerBound : selection.range.upperBound
            // Left and right only collapse the selection, to a character's edge.
            if motion == .left || motion == .right {
                let stops = rows.index(holding: from).map { rows[$0].caretStops } ?? []
                let edge =
                    motion == .left
                    ? stops.last { $0 <= from } : stops.first { $0 >= from }
                let isRowEnd = isCaretAtRowEnd && from == selection.head
                target = CaretTarget(byte: edge ?? from, isRowEnd: isRowEnd)
            }
        }
        let isFromLoaded = rowIndex(holding: from, in: rows) != nil
        if motion == .pageUp || motion == .pageDown {
            let delta = motion == .pageUp ? -pageRows : pageRows
            viewport.move { $0.scroll(by: Double(delta) * rowHeight) }
            if !isFromLoaded {
                guard let onTopRow = caretOnTopRow() else { return }
                target = onTopRow
            }
        }
        guard
            let target = target
                ?? destination(of: motion, from: from, pageRows: pageRows, in: rows)
        else { return isFromLoaded ? NSSound.beep() : reveal(from) }
        selection =
            extending
            ? VirtualTextSelection(anchor: selection.anchor, head: target.byte)
            : .caret(at: target.byte)
        // After the selection, whose change resets both.
        desiredCaretX = target.column
        isCaretAtRowEnd = target.isRowEnd
        reveal(target.byte)
    }

    /// Scrolls just far enough to show the caret `byte`. Where no loaded row has it, shows
    /// the text there from its row.
    func reveal(_ byte: UInt64) {
        guard let viewport else { return }
        pendingRevealByte = nil
        let loaded = viewport.loadedRows
        let visible = viewport.visibleRows
        // A row in view that is loaded, to count the caret's row from.
        guard let index = rowIndex(holding: byte, in: loaded),
            let position = visible.firstIndex(where: { $0 != nil }),
            let known = loaded.firstIndex(where: { $0.id == visible[position]?.id })
        else {
            pendingRevealByte = byte
            viewport.move { $0.jump(toByte: byte) }
            return
        }
        let top = rowTop(index - known + position)
        let bottom = top + rowHeight
        let limit = Double(textRect.height) - inset.bottom
        if top < inset.top {
            viewport.move { $0.scroll(by: top - inset.top) }
        } else if bottom > limit {
            viewport.move { $0.scroll(by: bottom - limit) }
        }
        revealColumn(of: byte, in: loaded[index])
    }

    /// The sideways part of a `reveal(_:)` that had to wait for its row.
    func revealPendingColumn() {
        guard let byte = pendingRevealByte, let rows = viewport?.loadedRows,
            let index = rowIndex(holding: byte, in: rows)
        else { return }
        revealColumn(of: byte, in: rows[index])
    }

    private func revealColumn(of byte: UInt64, in row: VirtualTextRow) {
        guard !isWrapping else {
            pendingRevealByte = nil
            return
        }
        guard let line = viewport?.lines.line(for: row.id) else { return pendingRevealByte = byte }
        pendingRevealByte = nil
        widenToFit(line)
        let x = Double(line.caretX(forUnit: row.unit(floorOf: byte)))
        let visibleWidth = viewportWidth - inset.left - inset.right
        if x < horizontalOffset {
            scrollHorizontally(to: x - Self.revealMargin)
        } else if x > horizontalOffset + visibleWidth {
            scrollHorizontally(to: x - visibleWidth + Self.revealMargin)
        }
    }

    /// As `index(holding:)`, but the head at a row's end stays with that row.
    private func rowIndex(holding byte: UInt64, in rows: [VirtualTextRow]) -> Int? {
        if isCaretAtRowEnd, byte == selection.head,
            let index = rows.firstIndex(where: { $0.isUnbrokenEnd(byte) })
        {
            return index
        }
        return rows.index(holding: byte)
    }

    // MARK: Destinations

    private func caretOnTopRow() -> CaretTarget? {
        guard let viewport, let top = viewport.visibleRows.compactMap(\.self).first,
            let index = viewport.loadedRows.firstIndex(where: { $0.id == top.id })
        else { return nil }
        let byte = top.bytes?.lowerBound ?? 0
        return caret(movingBy: 0, from: byte, at: index, in: viewport.loadedRows)
    }

    private func destination(
        of motion: VirtualTextMotion, from byte: UInt64, pageRows: Int, in rows: [VirtualTextRow]
    ) -> CaretTarget? {
        switch motion {
        case .textStart: return CaretTarget(byte: textBounds.lowerBound)
        case .textEnd: return CaretTarget(byte: textBounds.upperBound)
        case .wordLeft:
            if let target = content?.wordStart(before: byte) { return CaretTarget(byte: target) }
        case .wordRight:
            if let target = content?.wordEnd(after: byte) { return CaretTarget(byte: target) }
        default: break
        }
        guard let index = rowIndex(holding: byte, in: rows) else { return nil }
        let row = rows[index]
        switch motion {
        case .left: return characterStart(before: byte, at: index, in: rows)
        case .right: return characterEnd(after: byte, at: index, in: rows)
        // Words go on through the string too, so a row's end here is the next one's start.
        case .wordLeft: return wordStart(before: byte, in: rows)
        case .wordRight: return wordEnd(after: byte, in: rows)
        case .rowStart: return CaretTarget(byte: row.byteOffsets[0])
        case .rowEnd:
            let end = row.byteOffsets[row.contentUnitCount]
            return CaretTarget(byte: end, isRowEnd: row.isUnbrokenEnd(end))
        case .up: return caret(movingBy: -1, from: byte, at: index, in: rows)
        case .down: return caret(movingBy: 1, from: byte, at: index, in: rows)
        case .pageUp: return caret(movingBy: -pageRows, from: byte, at: index, in: rows)
        case .pageDown: return caret(movingBy: pageRows, from: byte, at: index, in: rows)
        case .textStart, .textEnd: return nil
        }
    }

    private func characterStart(
        before byte: UInt64, at index: Int, in rows: [VirtualTextRow]
    ) -> CaretTarget? {
        for row in rows[...index].reversed() {
            if let stop = row.caretStops.last(where: { $0 < byte }) {
                return CaretTarget(byte: stop)
            }
        }
        return byte == textBounds.lowerBound ? CaretTarget(byte: byte) : nil
    }

    private func characterEnd(
        after byte: UInt64, at index: Int, in rows: [VirtualTextRow]
    ) -> CaretTarget? {
        for row in rows[index...] {
            // Past the last stop is the line break, which leads to the row's end.
            if let stop = row.caretStops.first(where: { $0 > byte }) ?? row.bytes?.upperBound,
                stop > byte
            {
                return CaretTarget(byte: stop)
            }
        }
        return byte == textBounds.upperBound ? CaretTarget(byte: byte) : nil
    }

    private func wordStart(before byte: UInt64, in rows: [VirtualTextRow]) -> CaretTarget? {
        for row in rows.reversed() where row.byteOffsets.first ?? byte < byte {
            let unit = min(row.unit(floorOf: byte), row.contentUnitCount)
            if unit > 0 {
                let start = VirtualTextWords.start(before: unit, in: row.text)
                return CaretTarget(byte: row.byteOffsets[start])
            }
        }
        let isAtStart = rows.first?.bytes?.lowerBound == textBounds.lowerBound
        return isAtStart ? CaretTarget(byte: textBounds.lowerBound) : nil
    }

    private func wordEnd(after byte: UInt64, in rows: [VirtualTextRow]) -> CaretTarget? {
        for row in rows where row.byteOffsets.last ?? byte > byte {
            let unit = row.unit(floorOf: byte)
            if unit < row.contentUnitCount {
                let end = VirtualTextWords.end(after: unit, in: row.text)
                return CaretTarget(byte: row.byteOffsets[min(end, row.contentUnitCount)])
            }
        }
        let isAtEnd = rows.last?.bytes?.upperBound == textBounds.upperBound
        return isAtEnd ? CaretTarget(byte: textBounds.upperBound) : nil
    }

    /// The caret `delta` rows on, at the column the motion began at. Past the loaded rows it
    /// goes to the text's end if that is in sight, else as far as they go.
    private func caret(
        movingBy delta: Int, from byte: UInt64, at index: Int, in rows: [VirtualTextRow]
    ) -> CaretTarget? {
        guard let viewport else { return nil }
        let current = rows[index]
        guard
            let column = desiredCaretX
                ?? viewport.lines.line(for: current.id)?.caretX(
                    forUnit: current.unit(floorOf: byte))
        else { return nil }
        var destination = index + delta
        if !rows.indices.contains(destination) {
            if delta < 0, rows.first?.bytes?.lowerBound == textBounds.lowerBound {
                return CaretTarget(byte: textBounds.lowerBound, column: column)
            }
            if delta > 0, rows.last?.bytes?.upperBound == textBounds.upperBound {
                return CaretTarget(byte: textBounds.upperBound, column: column)
            }
            destination = delta < 0 ? 0 : rows.count - 1
            guard destination != index else { return nil }
        }
        let row = rows[destination]
        guard row.bytes != nil, let line = viewport.lines.line(for: row.id) else { return nil }
        let unit = line.caretUnit(nearestToX: column, in: row.text, limit: row.contentUnitCount)
        let target = row.byteOffsets[unit]
        return CaretTarget(byte: target, isRowEnd: row.isUnbrokenEnd(target), column: column)
    }

    // MARK: Standard commands

    /// Escape, which goes on up the responder chain as if the view did not take it.
    override func cancelOperation(_ sender: Any?) {
        onUserNavigation?()
        nextResponder?.doCommand(by: #selector(cancelOperation(_:)))
    }

    override func moveLeft(_ sender: Any?) { move(.left, extending: false) }
    override func moveRight(_ sender: Any?) { move(.right, extending: false) }
    override func moveUp(_ sender: Any?) { move(.up, extending: false) }
    override func moveDown(_ sender: Any?) { move(.down, extending: false) }
    override func moveWordLeft(_ sender: Any?) { move(.wordLeft, extending: false) }
    override func moveWordRight(_ sender: Any?) { move(.wordRight, extending: false) }
    // What Command-arrows send.
    override func moveToLeftEndOfLine(_ sender: Any?) { move(.rowStart, extending: false) }
    override func moveToRightEndOfLine(_ sender: Any?) { move(.rowEnd, extending: false) }
    override func moveToBeginningOfDocument(_ sender: Any?) { move(.textStart, extending: false) }
    override func moveToEndOfDocument(_ sender: Any?) { move(.textEnd, extending: false) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { move(.textStart, extending: false) }
    override func scrollToEndOfDocument(_ sender: Any?) { move(.textEnd, extending: false) }
    override func scrollPageUp(_ sender: Any?) { move(.pageUp, extending: false) }
    override func scrollPageDown(_ sender: Any?) { move(.pageDown, extending: false) }
    override func pageUp(_ sender: Any?) { move(.pageUp, extending: false) }
    override func pageDown(_ sender: Any?) { move(.pageDown, extending: false) }

    override func moveLeftAndModifySelection(_ sender: Any?) { move(.left, extending: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { move(.right, extending: true) }
    override func moveUpAndModifySelection(_ sender: Any?) { move(.up, extending: true) }
    override func moveDownAndModifySelection(_ sender: Any?) { move(.down, extending: true) }
    override func moveWordLeftAndModifySelection(_ sender: Any?) {
        move(.wordLeft, extending: true)
    }
    override func moveWordRightAndModifySelection(_ sender: Any?) {
        move(.wordRight, extending: true)
    }
    override func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) {
        move(.rowStart, extending: true)
    }
    override func moveToRightEndOfLineAndModifySelection(_ sender: Any?) {
        move(.rowEnd, extending: true)
    }
    override func moveToBeginningOfDocumentAndModifySelection(_ sender: Any?) {
        move(.textStart, extending: true)
    }
    override func moveToEndOfDocumentAndModifySelection(_ sender: Any?) {
        move(.textEnd, extending: true)
    }
    override func pageUpAndModifySelection(_ sender: Any?) { move(.pageUp, extending: true) }
    override func pageDownAndModifySelection(_ sender: Any?) { move(.pageDown, extending: true) }
}
