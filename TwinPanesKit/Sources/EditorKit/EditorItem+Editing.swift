import Foundation
import HexViewKit
import TwinPanesCore

/// Editing and undo for the tab (D62, docs/spec/storage.md#sessions-registry-and-first-edit-protection), through its session.
extension EditorItem {
    /// Typing within this long of the last keystroke, right where it left the cursor and
    /// in the same column, joins the same undo step.
    static let typingPause: Duration = .seconds(2)

    public var isDirty: Bool { session.isDirty }
    /// Whether a streamed Insert from File or large Paste is currently running.
    public var isStreamingInput: Bool { controller.isStreamingInput }
    /// Streams `url` into the hex editor at the current cursor/selection as one undo step.
    public func insertFile(at url: URL, scope: SecurityScope? = nil) {
        controller.insertFile(at: url, scope: scope)
    }
    /// Cancels an active streamed Insert from File or large Paste.
    public func cancelStreamInput() { controller.cancelStreamInput() }
    /// A read-only file can't be saved; its close sheet offers only Discard.
    public var canSave: Bool { session.access.isWritable }
    public var isSaving: Bool { session.isSaving }
    public func finishSaving() async { await session.finishSaving() }

    /// Saves the session (File › Save, and Save in the close sheet).
    public func save() async throws { try await session.save() }

    /// Saves the session to `url` and keeps editing that file (File › Save As…).
    /// URL-dependent view state refreshes on every attached view in `sessionChanged(.saved)`.
    public func saveAs(to url: URL, scope: SecurityScope? = nil) async throws {
        try await session.saveAs(to: url, scope: scope)
        didSaveAs?(url)
    }
    public var canUndo: Bool { session.canUndo }
    public var canRedo: Bool { session.canRedo }

    /// Drops every edit and its history (the close prompt's Discard).
    public func discardChanges() { session.revert() }

    /// Starts a new undo step on the next keystroke (after a cursor move or column switch).
    func breakTypingBurst() { lastTyping = nil }

    /// Checks readiness before an edit reads uncached bytes, surfacing the same status
    /// messages as `apply` and returning false if the edit must wait or fail.
    func prepareForEdit() -> Bool {
        do {
            try session.prepareForFirstEdit()
            return true
        } catch {
            reportEditError(error, at: nil)
            return false
        }
    }

    /// Applies a view edit with undo and burst coalescing; false reports a refusal.
    func apply(
        _ request: HexEditRequest, selectionBefore: Range<UInt64>,
        now: ContinuousClock.Instant = .now
    ) -> Bool {
        let continues =
            lastTyping.map {
                request.kind != .selectionDeletion && request.kind != .clipboard
                    && $0.kind == request.kind
                    && $0.column == request.column && now - $0.time < Self.typingPause
                    && selectionBefore.count <= 1 && selectionBefore.lowerBound == $0.cursorAfter
            } ?? false
        let newLength: UInt64
        switch request.replacement {
        case .bytes(let bytes):
            newLength = length - UInt64(request.range.count) + UInt64(bytes.count)
        case .zeros: newLength = length
        }
        // The selection a lone cursor makes: its byte in overwrite mode, none in insert.
        let after =
            isInsertMode
            ? request.cursorAfter..<request.cursorAfter
            : request.cursorAfter..<min(request.cursorAfter + 1, newLength)
        do {
            switch request.replacement {
            case .bytes(let bytes):
                try session.replace(
                    request.range, with: bytes,
                    selectionBefore: selectionBefore, selectionAfter: after, coalescing: continues)
            case .zeros:
                try session.zero(
                    request.range, selectionBefore: selectionBefore,
                    selectionAfter: after, coalescing: continues)
            }
        } catch {
            reportEditError(error, at: request.range.lowerBound)
            return false
        }
        lastTyping = Typing(
            kind: request.kind, column: request.column,
            cursorAfter: request.cursorAfter, time: now)
        return true
    }

    /// Replaces `range` with `bytes` as its own undo step ending with `selecting` (Replace
    /// in the find bar, docs/spec/editors.md#in-file-find-and-replace); false reports a refusal.
    func replace(_ range: Range<UInt64>, with bytes: Data, selecting: Range<UInt64>) -> Bool {
        do {
            try session.replace(
                range, with: bytes, selectionBefore: range, selectionAfter: selecting)
            return true
        } catch {
            reportEditError(error, at: range.lowerBound)
            return false
        }
    }

    func reportEditError(_ error: Error, at offset: UInt64?) {
        switch error {
        case EditorSessionError.readOnly(let reason):
            host?.showStatus("“\(title)” is read-only: \(reason)")
        case EditorSessionError.reloadedBeforeEdit:
            controller.bytesChanged()
            host?.showStatus("“\(title)” changed on disk and was reloaded")
        case EditorSessionError.downloadingBeforeEdit:
            host?.showStatus("“\(title)” is downloading from iCloud. Edit again once it’s here.")
        default:
            let action =
                offset.map { "Can't change the byte at \(Self.hex($0))" } ?? "Can't edit “\(title)”"
            host?.showStatus("\(action): \(error)")
        }
    }

    /// Goes back one undo step; returns the state to show, or nil if there's none.
    func undo() -> UndoStack.State? { session.undo() }

    /// Goes forward one step; returns the state to show, or nil if there's none.
    func redo() -> UndoStack.State? { session.redo() }

    /// The session changed, from this tab or elsewhere (a revert, later another view).
    /// This tab's own keystroke only needs the old find results gone and a redraw; the
    /// hex view then moves the cursor, which refreshes the status line and inspector
    /// once. Anything else also ends the typing burst and drops a half-typed byte.
    func sessionChanged(_ change: EditorSession.Change) {
        let wasTextCurrent = textRevision == contentRevision
        if change != .saving { contentRevision &+= 1 }
        if controller.isInspectorShown { controller.updateChecksumSelection() }
        if change == .edited { dropUnreachableEncodings() }
        guard change == .edited else {  // a save, or the file changing on disk
            if change == .saved, session.url != lastObservedURL {
                lastObservedURL = session.url
                controller.updateMarkdownDocumentLocation()
                leaveMarkdownIfNoLongerMarkdown()
                controller.syncMode()
            }
            updateTextEditability()  // the file's access may have changed
            if change == .fileChanged, session.fileState == .changed, session.readsLiveFile {
                outsideRewrites &+= 1
                if mode.usesTextSurface { syncTextWithSession() }
            } else if wasTextCurrent {
                markTextShown()  // the bytes are the same, only the revision moved on
            }
            updateStatus()
            onChange?()
            if change == .fileChanged { Task { await controller.outsideChange() } }
            return
        }
        if applyingTextEdit {
            // The text view already shows this edit: bring the revision and the hex view
            // along without reloading the text.
            if textSync == nil { markTextShown() }
            controller.syncHexWithSession()
            onChange?()
            return
        }
        if mode.usesTextSurface { syncTextWithSession() }
        let ownTyping = controller.applyingTypingEdit
        if !ownTyping { lastTyping = nil }
        if controller.isViewLoaded {
            if ownTyping {
                controller.clearFindResults()
                hexView.needsDisplay = true
            } else {
                hexView.clearPendingNibble()
                controller.bytesChanged()
            }
        }
        onChange?()
    }
}
