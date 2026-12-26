import AppKit

/// Keyboard, mouse and copy. Keys arrive as standard AppKit commands through
/// `interpretKeyEvents`, so the system key bindings apply (⌘↑ is
/// `moveToBeginningOfDocument:`, ⇧→ is `moveRightAndModifySelection:`, and so on).
extension HexView: NSMenuItemValidation {
    public override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        clipboardDestinationRevision &+= 1
        needsDisplay = true
        return true
    }

    public override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    private var rowBytes: Int64 { Int64(layout.bytesPerRow) }
    private var pageBytes: Int64 {
        rowBytes * max(1, Int64(position.viewHeight / rowHeight) - 1)
    }

    private func moveCursor(by delta: Int64, extending: Bool) {
        selection.move(by: delta, extending: extending)
        selectionChanged(reveal: true)
    }

    private func moveCursor(to offset: UInt64, extending: Bool) {
        selection.move(to: offset, extending: extending)
        selectionChanged(reveal: true)
    }

    private var rowStartOfCursor: UInt64 { layout.rowStart(layout.row(of: selection.cursor)) }

    public override func moveLeft(_ sender: Any?) {
        moveHorizontal(forward: false, extending: false)
    }
    public override func moveRight(_ sender: Any?) {
        moveHorizontal(forward: true, extending: false)
    }
    public override func moveUp(_ sender: Any?) { moveCursor(by: -rowBytes, extending: false) }
    public override func moveDown(_ sender: Any?) { moveCursor(by: rowBytes, extending: false) }
    public override func moveLeftAndModifySelection(_ sender: Any?) {
        moveHorizontal(forward: false, extending: true)
    }
    public override func moveRightAndModifySelection(_ sender: Any?) {
        moveHorizontal(forward: true, extending: true)
    }

    private func moveHorizontal(forward: Bool, extending: Bool) {
        guard activeColumn == .text, !options.textEncoding.isSingleByte, layout.length > 0 else {
            return moveCursor(by: forward ? 1 : -1, extending: extending)
        }
        if isInsertMode {
            if !extending && !selection.isCursorOnly {
                let target = forward ? selection.range.upperBound : selection.range.lowerBound
                return moveCursor(to: target, extending: false)
            }
            if forward {
                guard selection.cursor < layout.length else { return }
                let span = characterSpan(at: selection.cursor)
                moveCursor(to: span.upperBound, extending: extending)
            } else {
                guard selection.cursor > 0 else { return }
                let span = characterSpan(at: selection.cursor - 1)
                moveCursor(to: span.lowerBound, extending: extending)
            }
            return
        }
        // Overwrite mode: step whole character spans cleanly.
        if !extending {
            let targetSpan: Range<UInt64>
            if forward {
                let nextOffset = selection.range.upperBound
                targetSpan =
                    nextOffset < layout.length
                    ? characterSpan(at: nextOffset)
                    : characterSpan(at: layout.length - 1)
            } else {
                let prevOffset = selection.range.lowerBound
                targetSpan =
                    prevOffset > 0 ? characterSpan(at: prevOffset - 1) : characterSpan(at: 0)
            }
            selection.select(targetSpan)
            selectionChanged(reveal: true)
            return
        }
        let currentSpan = characterSpan(at: selection.cursor)
        let targetSpan: Range<UInt64>
        if forward {
            targetSpan =
                currentSpan.upperBound < layout.length
                ? characterSpan(at: currentSpan.upperBound) : currentSpan
        } else {
            targetSpan =
                currentSpan.lowerBound > 0
                ? characterSpan(at: currentSpan.lowerBound - 1) : currentSpan
        }
        extendSelection(toTextSpan: targetSpan, hitOffset: targetSpan.lowerBound)
    }

    /// Returns the file byte range of the decoded character containing `offset`, using
    /// cached bytes only (never blocking on disk I/O).
    func characterSpan(at offset: UInt64) -> Range<UInt64> {
        guard layout.length > 0, offset < layout.length else {
            return layout.length..<layout.length
        }
        let encoding = options.textEncoding
        guard !encoding.isSingleByte, let dataSource else { return offset..<(offset + 1) }
        let windowStart: UInt64
        let windowEnd: UInt64
        switch encoding {
        case .utf16LittleEndian, .utf16BigEndian:
            let unitStart = offset & ~1
            windowStart = unitStart >= 2 ? unitStart - 2 : 0
            windowEnd = min(layout.length, unitStart + 4)
        default:
            let context = UInt64(encoding.boundaryContextBytes)
            windowStart = offset >= context ? offset - context : 0
            windowEnd = min(layout.length, offset + 1 + context)
        }
        if let bytes = dataSource.cachedBytes(windowStart..<windowEnd),
            bytes.count == Int(windowEnd - windowStart)
        {
            return HexTextDecoder.characterRange(
                containing: offset, in: bytes, windowStart: windowStart, encoding: encoding)
        }
        return offset..<(offset + 1)
    }
    public override func moveUpAndModifySelection(_ sender: Any?) {
        moveCursor(by: -rowBytes, extending: true)
    }
    public override func moveDownAndModifySelection(_ sender: Any?) {
        moveCursor(by: rowBytes, extending: true)
    }
    public override func pageUp(_ sender: Any?) { moveCursor(by: -pageBytes, extending: false) }
    public override func pageDown(_ sender: Any?) { moveCursor(by: pageBytes, extending: false) }
    public override func pageUpAndModifySelection(_ sender: Any?) {
        moveCursor(by: -pageBytes, extending: true)
    }
    public override func pageDownAndModifySelection(_ sender: Any?) {
        moveCursor(by: pageBytes, extending: true)
    }
    public override func moveToBeginningOfLine(_ sender: Any?) {
        moveCursor(to: rowStartOfCursor, extending: false)
    }
    public override func moveToEndOfLine(_ sender: Any?) {
        moveCursor(to: rowStartOfCursor + UInt64(rowBytes - 1), extending: false)
    }
    public override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) {
        moveCursor(to: rowStartOfCursor, extending: true)
    }
    public override func moveToEndOfLineAndModifySelection(_ sender: Any?) {
        moveCursor(to: rowStartOfCursor + UInt64(rowBytes - 1), extending: true)
    }
    public override func moveToBeginningOfDocument(_ sender: Any?) {
        moveCursor(to: 0, extending: false)
    }
    public override func moveToEndOfDocument(_ sender: Any?) {
        moveCursor(to: .max, extending: false)
    }
    public override func moveToBeginningOfDocumentAndModifySelection(_ sender: Any?) {
        moveCursor(to: 0, extending: true)
    }
    public override func moveToEndOfDocumentAndModifySelection(_ sender: Any?) {
        moveCursor(to: .max, extending: true)
    }
    public override func scrollPageUp(_ sender: Any?) {
        position.scroll(by: -position.viewHeight)
        didScroll()
    }
    public override func scrollPageDown(_ sender: Any?) {
        position.scroll(by: position.viewHeight)
        didScroll()
    }
    public override func scrollToBeginningOfDocument(_ sender: Any?) {
        position.setOffset(0)
        didScroll()
    }
    public override func scrollToEndOfDocument(_ sender: Any?) {
        position.setOffset(position.maxOffset)
        didScroll()
    }
    public override func selectAll(_ sender: Any?) {
        selection.selectAll()
        selectionChanged(reveal: false)
    }
    /// Tab switches the active column between hex and text.
    public override func insertTab(_ sender: Any?) {
        activeColumn = activeColumn == .hex ? .text : .hex
        pendingNibble = nil
        needsDisplay = true
        delegate?.hexViewDidChangeColumn(self)
    }
    public override func insertBacktab(_ sender: Any?) { insertTab(sender) }

    // MARK: Mouse

    func offset(at point: NSPoint) -> (UInt64, HexLayout.Column)? {
        guard layout.length > 0 || isInsertMode else { return nil }
        let cell = (Double(point.x) + horizontalOffset - inset.left) / charWidth
        guard let hit = layout.hit(cell: cell) else { return nil }
        let y = Double(point.y) - inset.top + position.offset
        let row = min(UInt64(max(0, y) / rowHeight), layout.rowCount - 1)
        let last = isInsertMode ? layout.length : layout.length - 1
        return (min(layout.rowStart(row) + UInt64(hit.index), last), hit.column)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let (offset, column) = offset(at: point) else { return }
        activeColumn = column
        let extending = event.modifierFlags.contains(.shift)
        guard column == .text, !options.textEncoding.isSingleByte else {
            return moveCursor(to: offset, extending: extending)
        }
        let span = characterSpan(at: offset)
        if extending {
            extendSelection(toTextSpan: span, hitOffset: offset)
        } else if !isInsertMode || event.clickCount >= 2 {
            selection.select(span)
            selectionChanged(reveal: true)
        } else {
            moveCursor(to: span.lowerBound, extending: false)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // Dragging past the top or bottom edge scrolls.
        if point.y < 0 {
            position.scroll(by: Double(point.y))
            scrollers.reveal(.vertical)
        } else if point.y > bounds.height {
            position.scroll(by: Double(point.y - bounds.height))
            scrollers.reveal(.vertical)
        }
        let clamped = NSPoint(x: point.x, y: min(max(point.y, 0), bounds.height - 1))
        guard let (offset, _) = offset(at: clamped) else { return }
        guard activeColumn == .text, !options.textEncoding.isSingleByte else {
            return moveCursor(to: offset, extending: true)
        }
        extendSelection(toTextSpan: characterSpan(at: offset), hitOffset: offset)
    }

    private func extendSelection(toTextSpan span: Range<UInt64>, hitOffset: UInt64) {
        guard !span.isEmpty else { return moveCursor(to: span.lowerBound, extending: true) }
        if isInsertMode {
            if span.lowerBound >= selection.anchor {
                if span.lowerBound == selection.anchor && hitOffset == span.lowerBound {
                    moveCursor(to: span.lowerBound, extending: true)
                } else {
                    moveCursor(to: span.upperBound, extending: true)
                }
            } else {
                moveCursor(to: span.lowerBound, extending: true)
            }
            return
        }
        // Overwrite mode: preserve the full anchor character span regardless of drag direction.
        let anchorSpan = characterSpan(at: selection.anchor)
        if span.lowerBound >= anchorSpan.lowerBound {
            selection.select(anchorSpan.lowerBound..<span.upperBound)
            selectionChanged(reveal: true)
        } else {
            selection.move(to: anchorSpan.upperBound - 1, extending: false)
            selection.move(to: span.lowerBound, extending: true)
            selectionChanged(reveal: true)
        }
    }

    // MARK: Copy

    @objc public func copy(_ sender: Any?) {
        copySelection(as: activeColumn == .hex ? .hex : .text(options.textEncoding))
    }

    public func copySelection(as format: HexCopy.Format) {
        let range = selection.range
        guard !range.isEmpty, let dataSource else { return }
        guard range.count <= UInt64(HexCopy.maxBytes) else {
            delegate?.hexView(self, selectionTooLargeToCopy: range)
            return
        }
        // Taken now: the view may have left its window by the time the bytes are read.
        let pasteboard = pasteboard
        dataSource.readForCopy(range) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let data):
                let text = HexCopy.string(data, as: format)
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            case .failure(let error):
                NSSound.beep()
                self.delegate?.hexView(self, didFailToRead: error)
            }
        }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)): return !selection.range.isEmpty
        case #selector(delete(_:)):
            return !selection.range.isEmpty && delegate?.hexViewCanEdit(self) == true
        case #selector(cut(_:)):
            return canEditClipboard && !selection.range.isEmpty
                && selection.range.count <= HexCopy.maxBytes
        case #selector(paste(_:)):
            return canEditClipboard && (isInsertMode || length > 0)
                && pasteboard.availableType(from: [.string]) != nil
        case #selector(selectAll(_:)): return layout.length > 0
        default: return true
        }
    }
}
