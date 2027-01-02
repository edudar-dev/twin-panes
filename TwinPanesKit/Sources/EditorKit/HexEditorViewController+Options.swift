import AppKit
import HexViewKit
import TwinPanesCore
import WorkspaceKit

/// View options from the View menu, and menu validation (checkmarks on the current
/// choice). The menu item's `representedObject` carries the chosen value.
extension HexEditorViewController: NSMenuItemValidation {
    @objc func selectInsertMode(_ sender: NSSegmentedControl) {
        item?.isInsertMode = sender.selectedSegment == 0
    }

    private var bookmarkPosition: UInt64? {
        guard let item, !item.isMarkdownPreviewOnly, !isStreamingInput else { return nil }
        guard item.mode.usesTextSurface else { return hexView.selection.cursor }
        if item.largeText != nil { return item.selectedBytesInViewer?.lowerBound }
        return item.selectedBytesInText()?.lowerBound
    }

    /// Continue from the raw target while the caret still represents that jump.
    private var navigationPosition: UInt64? {
        guard let item, let position = bookmarkPosition else { return nil }
        guard let jump = roundedBookmark, jump.caret == position, jump.mode == item.mode,
            jump.revision == item.contentRevision, item.session.byteBookmarks.contains(jump.target)
        else { return position }
        return jump.target
    }

    @objc func toggleByteBookmark(_ sender: Any?) {
        guard let item, let offset = bookmarkPosition else { return }
        roundedBookmark = nil
        let session = item.session
        let marked = session.byteBookmarks.contains(offset)
        session.toggleByteBookmark(at: offset)
        if !marked && !session.byteBookmarks.contains(offset) {
            item.host?.showStatus("Limit of \(EditorSession.bookmarkLimit) bookmarks reached")
            return
        }
        let action = marked ? "Removed bookmark" : "Added bookmark"
        item.host?.showStatus("\(action) at \(EditorItem.hex(offset))")
    }

    @objc func nextByteBookmark(_ sender: Any?) {
        guard let offset = navigationPosition, let marks = item?.session.byteBookmarks,
            let target = marks.first(where: { $0 > offset }) ?? marks.first
        else { return }
        jumpToBookmark(target)
    }

    @objc func previousByteBookmark(_ sender: Any?) {
        guard let offset = navigationPosition, let marks = item?.session.byteBookmarks,
            let target = marks.last(where: { $0 < offset }) ?? marks.last
        else { return }
        jumpToBookmark(target)
    }

    @objc func listByteBookmarks(_ sender: Any?) {
        guard let menu = sender as? NSMenu, let item, let current = navigationPosition else {
            return
        }
        for offset in item.session.byteBookmarks {
            let entry = NSMenuItem(
                title: "\(EditorItem.hex(offset))  (\(offset))",
                action: #selector(goToByteBookmark(_:)), keyEquivalent: "")
            entry.representedObject = offset
            entry.state = offset == current ? .on : .off
            menu.addItem(entry)
        }
    }

    @objc func goToByteBookmark(_ sender: Any?) {
        guard let offset = (sender as? NSMenuItem)?.representedObject as? UInt64,
            bookmarkPosition != nil, item?.session.byteBookmarks.contains(offset) == true
        else { return }
        jumpToBookmark(offset)
    }

    private func jumpToBookmark(_ offset: UInt64) {
        guard let item else { return }
        if !item.mode.usesTextSurface {
            hexView.go(to: offset)
        } else if let viewer = item.largeText {
            viewer.selectSearchMatch(offset..<offset)
        } else {
            item.pendingTextSelection = offset..<offset
            item.applyPendingTextSelection()
            if let text = item.textView { text.window?.makeFirstResponder(text) }
        }
        roundedBookmark = nil
        if let caret = bookmarkPosition, caret != offset {
            roundedBookmark = (offset, caret, item.mode, item.contentRevision)
        }
    }

    @objc func toggleInsertMode(_ sender: Any?) { item?.isInsertMode.toggle() }

    @objc func toggleWrapLines(_ sender: Any?) {
        guard let item, item.mode.usesTextSurface else { return }
        if item.largeText != nil {
            item.wrapsLargeTextLines.toggle()
        } else {
            item.wrapsLines.toggle()
        }
    }

    private func adjustZoom(_ transform: (ViewerZoom) -> ViewerZoom) {
        guard let item else { return }
        if item.mode.usesTextSurface, item.largeText == nil,
            markdownController?.isPreviewFocused == true
        {
            item.markdownPreviewZoom = transform(item.markdownPreviewZoom)
        } else {
            item.zoom = transform(item.zoom)
        }
    }

    @objc func zoomIn(_ sender: Any?) { adjustZoom { $0.zoomedIn() } }
    @objc func zoomOut(_ sender: Any?) { adjustZoom { $0.zoomedOut() } }
    @objc func resetZoom(_ sender: Any?) { adjustZoom { _ in .actualSize } }

    @objc func setBytesPerRow(_ sender: Any?) {
        guard let value = (sender as? NSMenuItem)?.representedObject as? Int else { return }
        hexView.options.bytesPerRow = value == 0 ? .autoFit : .fixed(value)
        preferences?.options = hexView.options
        view.window?.invalidateRestorableState()
    }

    @objc func setGrouping(_ sender: Any?) {
        guard let value = (sender as? NSMenuItem)?.representedObject as? Int else { return }
        hexView.options.grouping = value
        preferences?.options = hexView.options
        item?.updateStatus()
        view.window?.invalidateRestorableState()
    }

    @objc func setOffsetBase(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
            let base = HexViewOptions.OffsetBase(rawValue: raw)
        else { return }
        hexView.options.offsetBase = base
        preferences?.options = hexView.options
        view.window?.invalidateRestorableState()
    }

    @objc func setTextEncoding(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
            let encoding = HexViewOptions.TextEncoding(rawValue: raw)
        else { return }
        hexView.options.textEncoding = encoding
        preferences?.options = hexView.options
        view.window?.invalidateRestorableState()
    }

    @objc func setByteOrder(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
            let order = HexViewOptions.ByteOrder(rawValue: raw)
        else { return }
        hexView.options.byteOrder = order
        preferences?.options = hexView.options
        item?.updateStatus()
        view.window?.invalidateRestorableState()
    }

    /// Commands on the hex view's bytes and options, which the text view has no use for.
    private static let hexOnlyActions: Set<Selector> = [
        #selector(copyAsHex(_:)), #selector(copyAsText(_:)), #selector(saveSelection(_:)),
        #selector(insertFromFile(_:)),
        #selector(toggleInspector(_:)), #selector(toggleInsertMode(_:)),
        #selector(toggleChecksum(_:)),
        #selector(setBytesPerRow(_:)), #selector(setGrouping(_:)), #selector(setOffsetBase(_:)),
        #selector(setTextEncoding(_:)), #selector(setByteOrder(_:)),
    ]

    /// Commands on the text view, which the hex view has no use for.
    private static let textOnlyActions: Set<Selector> = [
        #selector(toggleWrapLines(_:)), #selector(convertToUTF8(_:)),
        #selector(readTextAsEncoding(_:)), #selector(convertLineEndings(_:)),
    ]

    /// What the read-only large-text viewer does not have (D77, docs/spec/editors.md#read-only-large-text-viewer): what
    /// changes the text, and Find until it has its own. The other commands on the text are
    /// off because there is no `textEditor`. The menu and the dispatcher both ask here.
    private static let viewerRefusedActions: Set<Selector> = [
        #selector(undo(_:)), #selector(redo(_:)),
        #selector(editorShowReplace(_:)),
        #selector(editorReplace(_:)), #selector(editorReplaceAndFind(_:)),
        #selector(editorReplaceAll(_:)),
    ]

    /// Commands disabled while Markdown is in Preview-only layout (D-e, D-h).
    private static let previewRefusedActions: Set<Selector> = [
        #selector(undo(_:)), #selector(redo(_:)), #selector(goToOffset(_:)),
        #selector(toggleWrapLines(_:)), #selector(convertToUTF8(_:)),
        #selector(readTextAsEncoding(_:)), #selector(convertLineEndings(_:)),
        #selector(editorFindAll(_:)), #selector(editorUseSelectionForFind(_:)),
        #selector(editorShowReplace(_:)), #selector(editorReplace(_:)),
        #selector(editorReplaceAndFind(_:)), #selector(editorReplaceAll(_:)),
    ]

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if item?.isMarkdownPreviewOnly == true, let action = menuItem.action,
            Self.previewRefusedActions.contains(action)
        {
            if action == #selector(goToOffset(_:)) { menuItem.title = "Go to Line…" }
            return false
        }
        if item?.mode.usesTextSurface == true, item?.largeText != nil, let action = menuItem.action,
            Self.viewerRefusedActions.contains(action)
        {
            return false
        }
        if item?.mode.usesTextSurface != true, let action = menuItem.action,
            Self.textOnlyActions.contains(action)
        {
            return false
        }
        if item?.mode.usesTextSurface == true, let action = menuItem.action,
            Self.hexOnlyActions.contains(action)
        {
            return false
        }
        let options = hexView.options
        let value = menuItem.representedObject
        switch menuItem.action {
        case #selector(showTextMode(_:)):
            menuItem.state = item?.mode == .text ? .on : .off
            return item?.canEnterTextMode == true
        case #selector(showHexMode(_:)):
            menuItem.state = item?.mode == .hex ? .on : .off
        case #selector(toggleFollow(_:)):
            menuItem.state = item?.isFollowing == true ? .on : .off
            return item?.mode.usesTextSurface == true
        case #selector(ViewerZoomActions.zoomIn(_:)),
            #selector(ViewerZoomActions.zoomOut(_:)),
            #selector(ViewerZoomActions.resetZoom(_:)):
            return item != nil
        case #selector(toggleMarkdownPreview(_:)):
            menuItem.title =
                item?.markdownLayout == .source
                ? "Show Markdown Preview" : "Show Markdown Source"
            return item?.canUseMarkdownPreview == true
        case #selector(showMarkdownSource(_:)):
            menuItem.state = item?.markdownLayout == .source ? .on : .off
            return item?.canUseMarkdownPreview == true
        case #selector(showMarkdownSplit(_:)):
            menuItem.state = item?.markdownLayout == .split ? .on : .off
            return item?.canUseMarkdownPreview == true
        case #selector(showMarkdownPreview(_:)):
            menuItem.state = item?.markdownLayout == .preview ? .on : .off
            return item?.canUseMarkdownPreview == true
        case #selector(toggleWrapLines(_:)):
            let wraps = item?.largeText?.wrapsLines ?? item?.wrapsLines
            menuItem.state = wraps == true ? .on : .off
        case #selector(readTextAsEncoding(_:)):
            menuItem.state = isCurrentEncoding(menuItem) ? .on : .off
            return item?.canReadTextAsAnotherEncoding == true
        case #selector(convertLineEndings(_:)):
            menuItem.state = isCurrentLineEnding(menuItem) ? .on : .off
            return canConvertLineEndings(menuItem)
        case #selector(convertToUTF8(_:)):
            return item?.utf8ConversionOffer != .unavailable
        case #selector(toggleByteBookmark(_:)):
            guard let offset = bookmarkPosition else { return false }
            menuItem.state = item?.session.byteBookmarks.contains(offset) == true ? .on : .off
        case #selector(nextByteBookmark(_:)), #selector(previousByteBookmark(_:)),
            #selector(goToByteBookmark(_:)):
            return bookmarkPosition != nil && item?.session.byteBookmarks.isEmpty == false
        case #selector(goToOffset(_:)):
            let isText = item?.mode.usesTextSurface == true
            menuItem.title = isText ? "Go to Line…" : "Go to Offset…"
            return !isText || item?.canGoToLine == true
        case #selector(toggleInsertMode(_:)):
            menuItem.state = item?.isInsertMode == true ? .on : .off
            return item != nil
        case #selector(setBytesPerRow(_:)):
            let current: Int
            if case .fixed(let count) = options.bytesPerRow { current = count } else { current = 0 }
            menuItem.state = (value as? Int) == current ? .on : .off
        case #selector(setGrouping(_:)):
            menuItem.state = (value as? Int) == options.grouping ? .on : .off
        case #selector(setOffsetBase(_:)):
            menuItem.state = (value as? String) == options.offsetBase.rawValue ? .on : .off
        case #selector(setTextEncoding(_:)):
            menuItem.state = (value as? String) == options.textEncoding.rawValue ? .on : .off
        case #selector(setByteOrder(_:)):
            menuItem.state = (value as? String) == options.byteOrder.rawValue ? .on : .off
            return options.grouping > 1
        case #selector(insertFromFile(_:)):
            return item?.canSave == true && !isStreamingInput
        case #selector(copyAsHex(_:)), #selector(copyAsText(_:)), #selector(saveSelection(_:)),
            #selector(editorFindNext(_:)), #selector(editorFindPrevious(_:)),
            #selector(editorFindAll(_:)), #selector(editorUseSelectionForFind(_:)):
            return (item?.length ?? 0) > 0
        case #selector(undo(_:)):
            let can = item?.canUndo ?? false
            menuItem.title = can ? "Undo Typing" : "Undo"
            return can
        case #selector(redo(_:)):
            let can = item?.canRedo ?? false
            menuItem.title = can ? "Redo Typing" : "Redo"
            return can
        case #selector(editorSave(_:)):
            return item.map { $0.isDirty && $0.canSave } ?? false
        case #selector(editorRevertToSaved(_:)):
            return item.map { $0.isDirty && !$0.isSaving } ?? false
        case #selector(editorReplace(_:)), #selector(editorReplaceAndFind(_:)),
            #selector(editorReplaceAll(_:)):
            return item?.mode.usesTextSurface == true
                ? item?.canReplaceInText == true : item?.canSave == true
        case #selector(editorCloseFind(_:)):
            return isFindBarShown
        case #selector(toggleInspector(_:)):
            menuItem.title = isInspectorShown ? "Hide Inspector" : "Show Inspector"
        case #selector(toggleChecksum(_:)):
            return isInspectorShown && checksumSelection != nil
        default:
            break
        }
        return true
    }
}
