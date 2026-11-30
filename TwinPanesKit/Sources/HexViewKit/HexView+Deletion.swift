import AppKit

extension HexView {
    public override func deleteBackward(_ sender: Any?) {
        if !selection.isCursorOnly {
            deleteRange(selection.range, kind: .backwardDeletion)
        } else if selection.cursor > 0 {
            deleteRange((selection.cursor - 1)..<selection.cursor, kind: .backwardDeletion)
        } else {
            NSSound.beep()
        }
    }

    public override func deleteForward(_ sender: Any?) {
        let cursor = selection.cursor
        let range = selection.isCursorOnly ? cursor..<min(cursor + 1, length) : selection.range
        deleteRange(range, kind: .forwardDeletion)
    }

    @objc public func delete(_ sender: Any?) {
        deleteRange(selection.range, kind: .selectionDeletion)
    }

    private func deleteRange(_ range: Range<UInt64>, kind: HexEditRequest.Kind) {
        guard dataSource != nil, !range.isEmpty else { return NSSound.beep() }
        let cursor =
            !isInsertMode && kind == .forwardDeletion
            ? min(range.upperBound, length - 1) : range.lowerBound
        let request = HexEditRequest(
            range: range, replacement: isInsertMode ? .bytes(Data()) : .zeros,
            column: activeColumn, cursorAfter: cursor, kind: kind)
        if !apply(request) { NSSound.beep() }
    }
}
