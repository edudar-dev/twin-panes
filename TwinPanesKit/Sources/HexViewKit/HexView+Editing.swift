import AppKit

/// Typing (D62, docs/spec/editors.md#hex-mode). The view works out which byte a
/// key means and asks its delegate to write it; the delegate owns the edit model.
extension HexView {
    /// Typed characters arrive here through `interpretKeyEvents`.
    public override func insertText(_ insertString: Any) {
        let text = (insertString as? NSAttributedString)?.string ?? (insertString as? String) ?? ""
        for character in text where !type(character) {
            NSSound.beep()
            return
        }
    }

    /// Types one character at the start of the selection. Returns false if the key
    /// means nothing in the active column or the delegate refused the write.
    @discardableResult
    func type(_ character: Character) -> Bool {
        guard let dataSource, isInsertMode || layout.length > 0 else { return false }
        let offset = selection.range.lowerBound
        let finishesNibble = pendingNibble == offset && selection.isCursorOnly
        let range: Range<UInt64>
        let replacementBytes: Data
        let cursorAfter: UInt64
        var nibble: UInt64?
        switch activeColumn {
        case .hex:
            guard character.isASCII, let digit = character.hexDigitValue.map(UInt8.init) else {
                return false
            }
            if isInsertMode && !finishesNibble {
                range = selection.isCursorOnly ? offset..<offset : selection.range
            } else {
                range = offset..<(offset + 1)
            }
            let newLength = layout.length - UInt64(range.count) + 1
            let next = min(offset + 1, isInsertMode ? newLength : newLength - 1)
            let current: UInt8
            if isInsertMode && !finishesNibble {
                current = 0
            } else if let cached = dataSource.cachedBytes(offset..<(offset + 1))?.first {
                current = cached
            } else {
                guard delegate?.hexViewWillBeginEdit(self) != false else { return false }
                do {
                    guard let loaded = try dataSource.read(offset..<(offset + 1)).first else {
                        return false
                    }
                    current = loaded
                } catch {
                    delegate?.hexView(self, didFailToRead: error)
                    return false
                }
            }
            if finishesNibble {
                replacementBytes = Data([current & 0xF0 | digit])
                cursorAfter = next
            } else {
                replacementBytes = Data([digit << 4 | current & 0x0F])
                cursorAfter = offset
                nibble = offset
            }
        case .text:
            guard let encoded = options.textEncoding.encodedBytes(for: character) else {
                delegate?.hexView(self, cannotEncode: character)
                return false
            }
            let count = UInt64(encoded.count)
            if isInsertMode {
                range = selection.isCursorOnly ? offset..<offset : selection.range
            } else {
                guard offset + count <= layout.length else { return false }
                range = offset..<(offset + count)
            }
            let newLength = layout.length - UInt64(range.count) + count
            replacementBytes = encoded
            cursorAfter = min(offset + count, isInsertMode ? newLength : newLength - 1)
        }
        return apply(
            HexEditRequest(
                range: range, replacement: .bytes(replacementBytes),
                column: activeColumn, cursorAfter: cursorAfter), pendingNibble: nibble)
    }

    @discardableResult
    func apply(_ request: HexEditRequest, pendingNibble nibble: UInt64? = nil) -> Bool {
        guard delegate?.hexView(self, apply: request) == true else { return false }
        if selection.length != length {
            selection = HexSelection(length: length, includesEndPosition: isInsertMode)
            pendingPrefetch = nil
            failedPrefetch = nil
            relayout(keepingRow: true)
        }
        selection.move(to: request.cursorAfter)
        selectionChanged(reveal: true, pendingNibble: nibble)
        return true
    }
}
