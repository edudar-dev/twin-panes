import AppKit

extension HexView {
    private static var clipboardBusy = false
    var canEditClipboard: Bool {
        !Self.clipboardBusy && dataSource != nil && delegate?.hexViewCanEdit(self) == true
    }

    @objc public func cut(_ sender: Any?) { _ = cutSelection() }
    @objc public func paste(_ sender: Any?) {
        guard pasteboard.availableType(from: [.string]) != nil else { return }
        guard canEditClipboard else {
            return refuseClipboard(
                "A clipboard edit is already running, or this view cannot be edited")
        }
        let format: HexCopy.Format = activeColumn == .hex ? .hex : .text(options.textEncoding)
        if let rawData = pasteboard.data(forType: .string) {
            if rawData.count > HexCopy.streamPasteThreshold,
                delegate?.hexView(self, streamPaste: rawData, format: format) == true
            {
                return
            }
            if let text = String(data: rawData, encoding: .utf8) {
                _ = pasteString(text)
                return
            }
        }
        guard let text = pasteboard.string(forType: .string) else { return }
        if text.utf8.count > HexCopy.streamPasteThreshold,
            let rawData = text.data(using: .utf8),
            delegate?.hexView(self, streamPaste: rawData, format: format) == true
        {
            return
        }
        _ = pasteString(text)
    }

    func pasteString(_ text: String) -> Task<Void, Never>? {
        guard let isCurrent = beginClipboardEdit() else { return nil }
        let format: HexCopy.Format = activeColumn == .hex ? .hex : .text(options.textEncoding)
        return Task {
            defer { Self.clipboardBusy = false }
            do {
                let bytes = try await parsePaste(text, format)
                guard isCurrent() else { return refuseClipboard("The paste destination changed") }
                let start = selection.range.lowerBound, count = UInt64(bytes.count)
                let range: Range<UInt64>
                if isInsertMode {
                    range = selection.isCursorOnly ? start..<start : selection.range
                } else {
                    guard count <= length - start else {
                        return refuseClipboard("The paste would run past the end of the file")
                    }
                    range = start..<(start + count)
                }
                let cursor = isInsertMode ? start + count : min(start + count, length - 1)
                let edit = HexEditRequest(
                    range: range, replacement: .bytes(bytes), column: activeColumn,
                    cursorAfter: cursor, kind: .clipboard)
                if !apply(edit) { NSSound.beep() }
            } catch { refuseClipboard(error.localizedDescription) }
        }
    }

    func cutSelection() -> Task<Void, Never>? {
        guard let isCurrent = beginClipboardEdit() else { return nil }
        let range = selection.range, source = dataSource
        // Taken now: the view may have left its window by the time the bytes are read.
        let pasteboard = pasteboard
        let format: HexCopy.Format = activeColumn == .hex ? .hex : .text(options.textEncoding)
        return Task {
            defer { Self.clipboardBusy = false }
            guard !range.isEmpty, let source else { return }
            guard range.count <= HexCopy.maxBytes else {
                delegate?.hexView(self, selectionTooLargeToCopy: range)
                return
            }
            do {
                let bytes = try await withCheckedThrowingContinuation { done in
                    source.readForCopy(range) { done.resume(with: $0) }
                }
                guard bytes.count == range.count else {
                    return refuseClipboard("The selection could not be read completely")
                }
                let text = await ClipboardWork.string(bytes, format)
                guard isCurrent() else { return refuseClipboard("The cut destination changed") }
                pasteboard.clearContents()
                guard pasteboard.setString(text, forType: .string) else {
                    return refuseClipboard("Could not write the selection to the clipboard")
                }
                let edit = HexEditRequest(
                    range: range, replacement: isInsertMode ? .bytes(Data()) : .zeros,
                    column: activeColumn, cursorAfter: range.lowerBound, kind: .clipboard)
                if !apply(edit) { NSSound.beep() }
            } catch { refuseClipboard(error.localizedDescription) }
        }
    }

    private func beginClipboardEdit() -> (@MainActor () -> Bool)? {
        guard canEditClipboard else {
            refuseClipboard("A clipboard edit is already running, or this view cannot be edited")
            return nil
        }
        guard delegate?.hexViewWillBeginEdit(self) != false, let source = dataSource else {
            NSSound.beep()
            return nil
        }
        Self.clipboardBusy = true
        let revision = clipboardDestinationRevision, content = source.contentRevision
        return { [weak self, weak source] in
            guard let self, let source else { return false }
            return self.dataSource === source && self.clipboardDestinationRevision == revision
                && source.contentRevision == content
                && self.delegate?.hexViewCanEdit(self) == true
        }
    }

    private func refuseClipboard(_ message: String) {
        NSSound.beep()
        delegate?.hexView(self, didRefuseClipboard: message)
    }
}
