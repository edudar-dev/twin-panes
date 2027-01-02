import Foundation
import HexViewKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

/// What an editor tab saves to come back after a relaunch (D47, docs/spec/editors.md#editor-item-and-mode-routing). The
/// file is a security-scoped bookmark, so the sandbox lets the app open it again.
/// Unsaved edits come back through crash recovery, shared by every restored view.
public struct EditorState: Codable, Equatable, Sendable {
    public var fileBookmark: Data
    var selectionStart: UInt64
    var selectionEnd: UInt64
    var topRow: UInt64
    /// Byte offset of `topRow` when saved, so `.autoFit` can keep the same bytes in view
    /// after the window width changes. Optional for v1 compatibility.
    var topOffset: UInt64?
    /// 8, 16 or 32; 0 fits the view's width.
    var bytesPerRow: Int
    var grouping: Int
    var offsetBase: String
    var textEncoding: String
    var isInsertMode: Bool? = nil
    /// A `HexViewOptions.ByteOrder` raw value; nil in states saved before the option.
    var byteOrder: String? = nil
    /// An `EditorMode` raw value; nil in version 2 states, which were saved in Hex.
    var mode: String? = nil
    /// Nil in version 3 states written before Wrap Lines existed: wrapped.
    var wrapsLines: Bool? = nil
    /// Older states open the large-text viewer unwrapped.
    var wrapsLargeTextLines: Bool? = nil
    /// A `TextEncoding` raw value picked in Text › Encoding; nil reads by detection.
    var encodingOverride: String? = nil
    /// Markdown layout (`source`, `split`, `preview`); nil in versions 1–3.
    var markdownLayout: String? = nil
    /// Split fraction for Markdown Split layout; nil in versions 1–3 (defaults to `0.5`).
    var markdownSplitFraction: Double? = nil
    /// Per-tab zoom percent for Text/Large-Text/Hex; nil means 100%.
    var zoomPercent: Int? = nil
    /// Per-tab zoom percent for Markdown Preview; nil means 100%.
    var markdownPreviewZoomPercent: Int? = nil
}

extension EditorItem {
    /// The `EditorState` format this build writes and reads.
    public static let stateVersion = 4

    /// Nil when no bookmark can be made for the file: the tab is then left out.
    public var restorableState: ItemState? {
        let bookmark =
            (try? url.bookmarkData(options: .withSecurityScope))
            ?? (try? url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]))
        guard let bookmark else {
            return nil
        }
        let options = hexView.options
        let place = mode.usesTextSurface ? (largeText?.place ?? pendingViewerPlace) : nil
        let selection =
            place?.selectedBytes
            ?? (mode.usesTextSurface ? selectedBytesInText() ?? pendingTextSelection : nil)
            ?? hexView.selection.range
        let bytesPerRow: Int
        if case .fixed(let count) = options.bytesPerRow {
            bytesPerRow = count
        } else {
            bytesPerRow = 0
        }
        let layoutBytesPerRow = hexView.layout.bytesPerRow
        let topOffset: UInt64? =
            place?.topByte
            ?? (layoutBytesPerRow > 0 ? hexView.topRow * UInt64(layoutBytesPerRow) : nil)
        let state = EditorState(
            fileBookmark: bookmark, selectionStart: selection.lowerBound,
            selectionEnd: selection.upperBound, topRow: hexView.topRow, topOffset: topOffset,
            bytesPerRow: bytesPerRow, grouping: options.grouping,
            offsetBase: options.offsetBase.rawValue, textEncoding: options.textEncoding.rawValue,
            isInsertMode: isInsertMode, byteOrder: options.byteOrder.rawValue, mode: mode.rawValue,
            wrapsLines: wrapsLines,
            wrapsLargeTextLines: wrapsLargeTextLines, encodingOverride: encodingOverride?.rawValue,
            markdownLayout: isMarkdownType ? markdownLayout.rawValue : nil,
            markdownSplitFraction: isMarkdownType ? markdownSplitFraction : nil,
            zoomPercent: zoom.isActualSize ? nil : zoom.percent,
            markdownPreviewZoomPercent: (isMarkdownType && !markdownPreviewZoom.isActualSize)
                ? markdownPreviewZoom.percent : nil)
        // Encoding numbers, strings and data doesn't fail; if it did, the tab would only
        // be left out of the saved window.
        guard let payload = try? JSONEncoder().encode(state) else { return nil }
        return ItemState(kind: .editor, version: Self.stateVersion, payload: payload)
    }

    /// The editor state saved in `state`, or nil when it isn't an editor's.
    public static func editorState(from state: ItemState) -> EditorState? {
        guard state.kind == .editor, (1...Self.stateVersion).contains(state.version) else {
            return nil
        }
        // Nil is the restorer's "can't use this state": the tab is skipped.
        return try? JSONDecoder().decode(EditorState.self, from: state.payload)
    }

    /// Puts back the saved view options, selection and scroll position, clamped to the
    /// file as it is now; values this build doesn't know keep their defaults.
    public func restoreView(_ state: EditorState) {
        // The app restores a tab before showing it. Until the view loads, the hex view
        // has no data source and takes the file as empty, clamping the selection to 0.
        _ = controller.view
        isInsertMode = state.isInsertMode ?? true
        wrapsLines = state.wrapsLines ?? true
        wrapsLargeTextLines = state.wrapsLargeTextLines ?? false
        encodingOverride = state.encodingOverride.flatMap(TextEncoding.init(rawValue:))
        zoom = state.zoomPercent.map(ViewerZoom.init(percent:)) ?? .actualSize
        markdownPreviewZoom =
            state.markdownPreviewZoomPercent.map(ViewerZoom.init(percent:)) ?? .actualSize
        hexView.options = Self.options(from: state)
        defer { restoreMode(state) }
        guard length > 0 else {
            controller.pendingScroll = nil
            return
        }
        let lastPosition = isInsertMode ? length : length - 1
        let start = min(state.selectionStart, lastPosition)
        // A lone insert-mode bar selects nothing; an overwrite box selects its byte.
        let minimumEnd = isInsertMode ? start : start + 1
        let end = min(max(state.selectionEnd, minimumEnd), length)
        hexView.select(start..<end)
        let targetRow =
            state.topOffset.map { $0 / UInt64(max(hexView.layout.bytesPerRow, 1)) }
            ?? state.topRow
        hexView.scroll(toTopRow: targetRow)
        controller.pendingScroll = HexEditorViewController.PendingScroll(
            topOffset: state.topOffset, topRow: state.topRow)
    }

    /// Version 2 states have no mode and stay in Hex. Legacy v3 `"markdown"` states restore in Text.
    private func restoreMode(_ state: EditorState) {
        let restoredMode: EditorMode? =
            switch state.mode {
            case "markdown": .text
            case let raw?: EditorMode(rawValue: raw)
            case nil: nil
            }
        guard let savedMode = restoredMode, savedMode.usesTextSurface, canEnterTextMode else {
            return
        }
        if isMarkdownType {
            if let fraction = state.markdownSplitFraction {
                markdownSplitFraction = MarkdownModeViewController.clampedSplitFraction(fraction)
            }
            let targetLayout =
                state.markdownLayout.flatMap(MarkdownLayout.init(rawValue:)) ?? .source
            markdownLayout = targetLayout
            pendingMarkdownLayout = targetLayout
        }
        let start = min(state.selectionStart, length)
        let end = min(max(state.selectionEnd, start), length)
        pendingViewerPlace = LargeTextPlace(
            selectedBytes: start..<end, topByte: min(state.topOffset ?? 0, length))
        if mode.usesTextSurface {
            pendingTextSelection = start..<end
            applyPendingTextSelection()
        } else {
            setMode(savedMode)
        }
        if let largeText, let place = pendingViewerPlace {
            pendingViewerPlace = nil
            pendingTextSelection = nil
            largeText.place = place
        }
    }

    private static func options(from state: EditorState) -> HexViewOptions {
        var options = HexViewOptions()
        if state.bytesPerRow == 0 {
            options.bytesPerRow = .autoFit
        } else if HexViewOptions.allowedBytesPerRow.contains(state.bytesPerRow) {
            options.bytesPerRow = .fixed(state.bytesPerRow)
        }
        if HexViewOptions.allowedGrouping.contains(state.grouping) {
            options.grouping = state.grouping
        }
        options.offsetBase =
            HexViewOptions.OffsetBase(rawValue: state.offsetBase) ?? options.offsetBase
        options.textEncoding =
            HexViewOptions.TextEncoding(rawValue: state.textEncoding) ?? options.textEncoding
        options.byteOrder =
            state.byteOrder.flatMap(HexViewOptions.ByteOrder.init) ?? options.byteOrder
        return options
    }
}
