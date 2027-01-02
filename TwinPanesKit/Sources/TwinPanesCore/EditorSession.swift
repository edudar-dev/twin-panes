import Foundation

public enum EditorSessionError: Error, Equatable, CustomStringConvertible {
    /// The session can't change its file (D14,
    /// docs/spec/storage.md#regular-file-scope-and-access-modes).
    case readOnly(AccessMode.ReadOnlyReason)
    /// A reload can't discard edits while a save is running or queued.
    case saveInProgress
    /// The file changed on disk before the first edit; the session reloaded it instead of
    /// applying an edit computed from stale bytes.
    case reloadedBeforeEdit
    /// The file's bytes were only in iCloud at the first edit: the download has started,
    /// and the edit is refused until it's done, since a clone of an evicted file would
    /// hold no bytes (D55, docs/spec/storage.md#sessions-registry-and-first-edit-protection).
    case downloadingBeforeEdit

    public var description: String {
        switch self {
        case .readOnly(let reason): return "The file is read-only: \(reason)"
        case .saveInProgress: return "A save is already in progress"
        case .reloadedBeforeEdit: return "The file changed on disk and was reloaded"
        case .downloadingBeforeEdit: return "The file is being downloaded from iCloud"
        }
    }
}

/// One open file and its edit history (D30,
/// docs/spec/storage.md#sessions-registry-and-first-edit-protection): the `EditBuffer`, the
/// undo stack, the version on disk, and the file's identity and access. Tabs that show
/// it keep only presentation (selection, find, view options) and follow it through
/// `observe(_:_:)`.
///
/// Main-actor only, like its `EditBuffer`; other threads read `snapshot`s.
@MainActor
public final class EditorSession {
    /// What changed, for observers.
    public enum Change: Equatable, Sendable {
        /// The bytes changed: an edit, undo, redo or revert.
        case edited
        /// A save finished: the saved version, and maybe the file's identity, changed.
        case saved
        /// `isSaving` or `saveProgress` changed.
        case saving
        /// Another app changed or deleted the file while the session has unsaved edits
        /// (`fileState` says which); a clean session just reloads.
        case fileChanged
        /// The session closed (its editor tab closed or the app quit).
        case closed
    }

    /// The file on disk compared with what the session last opened or saved.
    public enum FileState: Equatable, Sendable {
        case unchanged
        /// Changed by someone else; the next save writes the whole file.
        case changed
        case deleted
    }

    public let id = UUID()
    /// The file; Save As moves the session to another one.
    public internal(set) var url: URL
    /// Keeps sandbox access to `url` for as long as the session lives
    /// (docs/spec/sandbox.md#security-scope-lifetimes).
    public internal(set) var scope: SecurityScope?
    /// Scopes of files the session edited before a Save As; kept, since the original
    /// pieces still read the file it opened.
    var earlierScopes: [SecurityScope] = []
    public internal(set) var buffer: EditBuffer
    /// Where session folders go (`SessionFolder.defaultRoot` in the app); nil keeps no
    /// folder and no clone.
    public let sessionsRoot: URL?
    /// Whether the file is only in iCloud at the first edit; tests stand in for it.
    var cloudDownloads: any CloudDownloads = RealCloudDownloads()
    /// Made on the first edit: the clone the original pieces read, the add buffer, and
    /// the manifest (D34, docs/spec/storage.md#sessions-registry-and-first-edit-protection).
    public internal(set) var folder: SessionFolder?
    /// The clone failed (another volume): the original pieces read the live file.
    public internal(set) var isNarrowed = false
    /// See `FileState`; `.unchanged` again after a save or reload.
    public internal(set) var fileState = FileState.unchanged
    /// Watches the file for outside changes (made at init, stopped at close).
    var watcher: FileWatcher?
    /// Watches instead of `watcher` while the session follows its file.
    var follower: FileFollower?
    /// The loaded version's ends, to tell an append from a rewrite; nil until looked at.
    var appendProbe: AppendProbe?
    /// The look at a followed file under way.
    var followLook: Task<Void, Never>?
    var changeArrivedWhileLooking = false
    /// How long writes are gathered before a followed file is read; tests shorten it.
    var followInterval = FileFollower.interval
    /// A change arrived during a save; it's looked at when the save is done.
    var changeArrivedWhileSaving = false
    /// The outside change last reported, so one change is reported once.
    var lastOutsideChange: FileIdentity?
    /// Came back from a crash (its tab says so while the edits are unsaved).
    public private(set) var wasRecovered = false
    /// True once `close()` has run.
    public internal(set) var isClosed = false
    /// The operation journal in `folder`; nil before the first edit, or after it failed
    /// to write (edits go on, unprotected).
    var journal: SessionJournal?
    /// The file as last opened or saved.
    public internal(set) var identity: FileIdentity
    public internal(set) var access: AccessMode
    /// The version that is on disk.
    public internal(set) var savedTree: PieceTree
    public internal(set) var undoStack = UndoStack()
    /// Writes the file (see `save()`); a test can give it another `FileSystem`.
    public let saver: Saver
    /// The last save started or queued, and how many are running or queued (at most 2).
    var saveTail: Task<Void, Error>?
    var savesPending = 0
    /// How much of the running save is written, from 0 to 1; nil when none runs or it
    /// hasn't reported yet. A change of it is announced as `.saving`.
    public internal(set) var saveProgress: Double?
    /// True while one view is already asking the user about an outside change.
    public var isHandlingOutsideChange = false
    /// Counts the saves started, so a report from an earlier one is told apart.
    var saveNumber = 0
    private var views: [ViewRef] = []
    private var observers: [Observer] = []

    private struct ViewRef {
        weak var owner: AnyObject?
    }

    private struct Observer {
        weak var owner: AnyObject?
        let handler: @MainActor (Change) -> Void
    }

    /// Opens `url`. Throws `ByteSourceError` for anything but a readable regular file.
    public init(
        url: URL, scope: SecurityScope? = nil, addDirectory: URL? = nil, saver: Saver = Saver(),
        sessionsRoot: URL? = nil
    ) throws {
        self.url = url
        self.scope = scope
        self.saver = saver
        self.sessionsRoot = sessionsRoot
        let source = try ByteSource(url: url)
        buffer =
            try addDirectory.map { try EditBuffer(original: source, addDirectory: $0) }
            ?? EditBuffer(original: source)
        identity = source.identity
        access = AccessMode.of(url)
        savedTree = buffer.tree
    }

    /// Reopens a session that crashed, from its folder (D15,
    /// docs/spec/storage.md#crash-recovery-and-external-change-detection). Its file
    /// is the manifest's (by bookmark, else by path, even if it's gone); the clone, the
    /// add buffer and the journal give back its current and saved versions. It comes
    /// back dirty, with no undo history, and goes on journaling into the same folder.
    public init(recovering folder: SessionFolder, saver: Saver = Saver()) throws {
        let manifest = try folder.manifest()
        var stale = false
        let resolved = manifest.bookmark.flatMap {
            try? URL(
                resolvingBookmarkData: $0,
                options: [.withSecurityScope, .withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        let target = resolved ?? URL(fileURLWithPath: manifest.path)
        let targetScope = resolved.map(SecurityScope.init)
        // A save in place that didn't commit is undone first (strategy B).
        let rolledBack = try withExtendedLifetime(targetScope) {
            try SaveJournal.rollBackIfNeeded(
                folder.file(SaveJournal.fileName), targetURL: target, fileSystem: saver.fileSystem)
        }
        let refreshed = rolledBack ? try? FileIdentity(url: target) : nil
        if (stale && resolved != nil) || rolledBack {
            let mark = stale ? try? resolved?.bookmarkData(options: .withSecurityScope) : nil
            try? folder.updateManifest(
                SessionManifest(
                    path: target.path, bookmark: mark ?? manifest.bookmark,
                    identity: refreshed ?? manifest.identity))
        }
        (url, scope, self.saver) = (target, targetScope, saver)
        sessionsRoot = folder.url.deletingLastPathComponent()
        let clone = try ByteSource(url: folder.file(Self.cloneName))
        guard let addFile = Self.addBufferFile(in: folder) else {
            throw ByteSourceError.openFailed(path: folder.url.path, errno: ENOENT)
        }
        let add = try AddBuffer(reopening: addFile)
        let data = (try? Data(contentsOf: folder.file(SessionJournal.fileName))) ?? Data()
        let decoded = JournalFormat.decode(data)
        let (tree, saved) = JournalFormat.replay(decoded.records, originalLength: clone.length)
        buffer = EditBuffer(original: clone, add: add, tree: tree)
        identity = refreshed ?? manifest.identity
        access = AccessMode.of(url)
        savedTree = saved
        self.folder = folder
        wasRecovered = true
        journal = try SessionJournal(
            reopening: folder, records: decoded.records, validLength: decoded.validLength,
            add: add, fileSystem: saver.fileSystem)
    }

    /// The add buffer's file in a session folder (in the subfolder `AddBuffer` makes).
    static func addBufferFile(in folder: SessionFolder) -> URL? {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []
        return entries.lazy.map {
            folder.url.appendingPathComponent($0).appendingPathComponent("add-buffer")
        }
        .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    deinit {
        if let folder {
            try? folder.markClosed()
            folder.delete()
        }
    }

    public var length: UInt64 { buffer.length }
    /// The current version, for reading on any thread.
    public var snapshot: EditSnapshot { buffer.snapshot() }
    /// The current version differs from the one on disk.
    public var isDirty: Bool { !buffer.tree.isSameVersion(as: savedTree) }
    /// Whether `tree` is the current, the saved or an undoable or redoable version.
    public func canShow(_ tree: PieceTree) -> Bool {
        buffer.tree.isSameVersion(as: tree) || savedTree.isSameVersion(as: tree)
            || undoStack.containsVersion(tree)
    }
    /// Bound both the menu and the cost of each undo snapshot.
    public static let bookmarkLimit = 32
    var bookmarks: [UUID: UInt64] = [:]

    /// Sorted, distinct navigation positions, including the end of the file.
    public var byteBookmarks: [UInt64] { Set(bookmarks.values).sorted() }

    /// Adds or removes the mark at a valid byte position.
    public func toggleByteBookmark(at offset: UInt64) {
        guard offset <= length, !isClosed else { return }
        if bookmarks.values.contains(offset) {
            bookmarks = bookmarks.filter { $0.value != offset }
        } else if bookmarks.count < Self.bookmarkLimit {
            bookmarks[UUID()] = offset
        }
    }

    /// Keep the relative position inside a replacement, clamped to its end.
    /// A mark at an insertion follows the original bytes to the right.
    private func moveBookmarks(in range: Range<UInt64>, inserted: UInt64) {
        guard !bookmarks.isEmpty, range.upperBound - range.lowerBound != inserted else { return }
        bookmarks = bookmarks.mapValues { offset in
            guard offset >= range.lowerBound else { return offset }
            if offset < range.upperBound {
                return min(offset, range.lowerBound + inserted)
            }
            return offset - range.upperBound + range.lowerBound + inserted
        }
    }

    public var canUndo: Bool { undoStack.canUndo }
    public var canRedo: Bool { undoStack.canRedo }

    /// Overwrites `bytes` at `offset` and records an undo step from `selectionBefore` to
    /// `selectionAfter`; with `coalescing`, it extends the last step instead (a typing
    /// burst). Throws `EditorSessionError.readOnly`, `.reloadedBeforeEdit` or
    /// `ByteSourceError.truncated` without changing anything.
    public func overwrite(
        _ bytes: Data, at offset: UInt64, selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>, coalescing: Bool = false
    ) throws {
        try edit(from: selectionBefore, to: selectionAfter, coalescing: coalescing) {
            try buffer.overwrite(at: offset, with: bytes)
        }
    }

    /// Replaces `range` with `bytes` (an insert, a delete, or typing or pasting over a
    /// selection; D62, docs/spec/storage.md#sessions-registry-and-first-edit-protection) and
    /// records an undo step from `selectionBefore`
    /// to `selectionAfter`; with `coalescing`, it extends the last step instead. An empty
    /// range with no bytes changes nothing and records nothing. Throws
    /// `EditorSessionError.readOnly`, `.reloadedBeforeEdit` or `ByteSourceError.truncated`
    /// without changing anything.
    public func replace(
        _ range: Range<UInt64>, with bytes: Data, selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>, coalescing: Bool = false
    ) throws {
        guard !range.isEmpty || !bytes.isEmpty else { return }
        try edit(from: selectionBefore, to: selectionAfter, coalescing: coalescing) {
            try buffer.replace(range, with: bytes)
            moveBookmarks(in: range, inserted: UInt64(bytes.count))
        }
    }

    /// Applies `edits` (sorted, not overlapping; D72) as one undo step
    /// from `selectionBefore` to `selectionAfter`, journaled as one change; with
    /// `coalescing`, it extends the last step instead. Edits that change nothing record
    /// nothing. Throws as `replace(_:with:…)` does, or `RangeReplacementError`, without
    /// changing anything.
    public func replace(
        _ edits: [RangeReplacement], selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>, coalescing: Bool = false
    ) throws {
        guard edits.contains(where: { !$0.range.isEmpty || !$0.bytes.isEmpty }) else { return }
        try edit(from: selectionBefore, to: selectionAfter, coalescing: coalescing) {
            try buffer.replace(edits)
            if !bookmarks.isEmpty {
                for edit in edits.reversed() {
                    moveBookmarks(in: edit.range, inserted: UInt64(edit.bytes.count))
                }
            }
        }
    }

    /// A rewrite of `span` in the current version, to run off the main actor. Refuses a
    /// read-only file and runs the first edit's protection (the clone) before any byte is
    /// written; the rewrite gets the add buffer's free space for its check. Throws as
    /// `replace(_:with:…)` does, without changing anything.
    public func startSpanRewrite(of span: Range<UInt64>) throws -> SpanRewrite {
        if case .readOnly(let reason) = access { throw EditorSessionError.readOnly(reason) }
        guard span.upperBound <= length else {
            throw ByteSourceError.truncated(expected: span.upperBound, available: length)
        }
        if folder == nil { try protectBeforeFirstEdit() }
        let add = try buffer.makeAddBufferIfNeeded()
        return SpanRewrite(
            snapshot: snapshot, span: span, add: add,
            availableSpace: saver.fileSystem.availableCapacity(for: add.url))
    }

    /// Puts `written` in place of its span as one undo step from `selectionBefore` to
    /// `selectionAfter`, journaled as one change. Throws `SpanRewriteError.fileEdited`
    /// without changing anything when the version changed since the rewrite started; the
    /// bytes it wrote stay unused.
    public func finishSpanRewrite(
        _ written: SpanRewrite.Written, selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>
    ) throws {
        // A reload or recovery swaps the buffer, and with it the add buffer.
        guard buffer.tree.isSameVersion(as: written.base), buffer.add === written.add else {
            throw SpanRewriteError.fileEdited
        }
        guard !written.span.isEmpty || !written.added.isEmpty else { return }
        try edit(from: selectionBefore, to: selectionAfter, coalescing: false) {
            buffer.replace(written.span, withAdded: written.added)
            moveBookmarks(
                in: written.span, inserted: written.added.upperBound - written.added.lowerBound)
        }
    }

    /// Zeroes `range` without storing its bytes, recording the selections for undo.
    /// Refusals and coalescing follow `replace`; an empty range records no edit.
    public func zero(
        _ range: Range<UInt64>, selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>, coalescing: Bool = false
    ) throws {
        guard !range.isEmpty else { return }
        try edit(from: selectionBefore, to: selectionAfter, coalescing: coalescing) {
            try buffer.zero(range)
        }
    }

    /// Makes `change` to the buffer one edit: refused while read-only, after the first
    /// edit's protection (the clone), then recorded for undo, journaled and announced.
    /// A `change` that throws leaves the tree, history and observers untouched.
    private func edit(
        from selectionBefore: Range<UInt64>, to selectionAfter: Range<UInt64>,
        coalescing: Bool, _ change: () throws -> Void
    ) throws {
        if case .readOnly(let reason) = access { throw EditorSessionError.readOnly(reason) }
        if folder == nil { try protectBeforeFirstEdit() }
        var before = UndoStack.State(tree: buffer.tree, selection: selectionBefore)
        before.bookmarks = bookmarks
        try change()
        var after = UndoStack.State(tree: buffer.tree, selection: selectionAfter)
        after.bookmarks = bookmarks
        undoStack.record(before: before, after: after, coalescing: coalescing)
        journalChange(from: before.tree)
        notify(.edited)
    }

    /// Goes back one step; returns the version and selection to show, or nil.
    public func undo() -> UndoStack.State? { restore(undoStack.undo()) }

    /// Goes forward one step; returns the version and selection to show, or nil.
    public func redo() -> UndoStack.State? { restore(undoStack.redo()) }

    /// Goes back to the version on disk and forgets the undo history (Revert to Saved,
    /// and the close prompt's Discard).
    public func revert() {
        guard !isSaving else { return }
        let old = buffer.tree
        buffer.restore(savedTree)
        journalChange(from: old)
        bookmarks.removeAll()
        undoStack = UndoStack()
        notify(.edited)
    }

    /// Records a live editor view displaying this session.
    public func attachView(_ owner: AnyObject) {
        views.removeAll { $0.owner == nil }
        guard !views.contains(where: { $0.owner === owner }) else { return }
        views.append(ViewRef(owner: owner))
    }

    /// Removes `owner` from the session's live views and returns whether no live views
    /// remain attached (so the caller should stop watching and close the session).
    @discardableResult
    public func detachView(_ owner: AnyObject) -> Bool {
        views.removeAll { $0.owner == nil || $0.owner === owner }
        return views.isEmpty
    }

    /// A snapshot for coordinating presentation across the session's live views.
    package var attachedViews: [AnyObject] { views.compactMap(\.owner) }

    /// How many live editor views are currently attached to this session.
    public var viewCount: Int { views.count { $0.owner != nil } }

    /// Calls `handler` after every change for as long as `owner` lives.
    public func observe(_ owner: AnyObject, _ handler: @escaping @MainActor (Change) -> Void) {
        observers.append(Observer(owner: owner, handler: handler))
    }

    /// Stops delivering change notifications to `owner`.
    public func unobserve(_ owner: AnyObject) {
        observers.removeAll { $0.owner == nil || $0.owner === owner }
    }

    private func restore(_ state: UndoStack.State?) -> UndoStack.State? {
        guard let state else { return nil }
        let old = buffer.tree
        buffer.restore(state.tree)
        // Only move live marks. A mark created after this step has no earlier position.
        for (id, offset) in bookmarks {
            bookmarks[id] = state.bookmarks[id] ?? min(offset, length)
        }
        journalChange(from: old)
        notify(.edited)
        return state
    }

    func notify(_ change: Change) {
        // Undoing may leave the session clean, so following takes up again.
        defer { if change == .edited { lookForFollowedChanges() } }
        observers.removeAll { $0.owner == nil }
        for observer in observers where observer.owner != nil { observer.handler(change) }
    }
}
