import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
@Suite struct EditorSessionTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorSessionTests-\(UUID().uuidString)")
    let url: URL

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("file.bin")
        try Data((0..<64).map { UInt8($0) }).write(to: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func session() throws -> EditorSession {
        try EditorSession(url: url, addDirectory: folder.appendingPathComponent("add"))
    }

    func bytes(_ session: EditorSession, _ range: Range<UInt64>) throws -> [UInt8] {
        Array(try session.snapshot.read(range))
    }

    /// Counts the changes a session reports to an owner that lives as long as the counter.
    final class Counter {
        var changes: [EditorSession.Change] = []
    }

    @Test func byteBookmarksTrackEditsAndHistory() throws {
        defer { cleanUp() }
        let session = try session()
        session.toggleByteBookmark(at: 4)
        session.toggleByteBookmark(at: 8)
        session.toggleByteBookmark(at: session.length)
        #expect(!session.isDirty && !session.canUndo)
        try session.replace(
            4..<4, with: Data([1]), selectionBefore: 4..<4, selectionAfter: 5..<5)
        #expect(session.byteBookmarks == [5, 9, session.length])
        try session.replace(
            3..<10, with: Data(), selectionBefore: 3..<10, selectionAfter: 3..<3,
            coalescing: true)
        #expect(session.byteBookmarks == [3, session.length])
        _ = session.undo()
        #expect(session.byteBookmarks == [4, 8, session.length])
        session.toggleByteBookmark(at: 8)
        _ = session.redo()
        _ = session.undo()
        #expect(session.byteBookmarks == [4, session.length])
        session.revert()
        #expect(session.byteBookmarks.isEmpty)
    }

    @Test func byteBookmarksTrackBatchReplacements() throws {
        defer { cleanUp() }
        let session = try session()
        session.toggleByteBookmark(at: 5)
        session.toggleByteBookmark(at: 12)
        try session.replace(
            [RangeReplacement(0..<2, with: Data()), RangeReplacement(4..<8, with: Data([1, 2]))],
            selectionBefore: 0..<0, selectionAfter: 0..<0)
        #expect(session.byteBookmarks == [3, 8])
        session.toggleByteBookmark(at: 3)
        #expect(session.byteBookmarks == [8])
    }

    @Test func viewAttachmentTracksLiveViewsAndUnobserveStopsDelivery() throws {
        defer { cleanUp() }
        let session = try session()
        final class View {}
        let first = View()
        var second: View? = View()
        session.attachView(first)
        session.attachView(first)  // idempotent
        session.attachView(second!)
        #expect(session.viewCount == 2)

        let counter = Counter()
        session.observe(first) { counter.changes.append($0) }
        try session.overwrite(Data([0xAA]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        #expect(counter.changes == [.edited])
        session.unobserve(first)
        try session.overwrite(Data([0xBB]), at: 1, selectionBefore: 1..<2, selectionAfter: 2..<3)
        #expect(counter.changes == [.edited])

        second = nil
        #expect(session.viewCount == 1)
        #expect(session.detachView(first))
        #expect(session.viewCount == 0)
    }

    @Test func opensCleanWithTheFilesIdentityAndAccess() throws {
        defer { cleanUp() }
        let session = try session()
        #expect(session.length == 64 && !session.isDirty)
        #expect(session.access == .writable)
        #expect(session.identity == (try FileIdentity(url: url)))
        #expect(try bytes(session, 10..<12) == [10, 11])
        #expect(!session.canUndo && !session.canRedo)
        #expect(throws: ByteSourceError.self) {
            try EditorSession(url: folder.appendingPathComponent("missing"))
        }
    }

    @Test func editsUndoAndRedoAgainstTheSavedVersion() throws {
        defer { cleanUp() }
        let session = try session()
        let counter = Counter()
        session.observe(counter) { counter.changes.append($0) }

        try session.overwrite(Data([0xAA]), at: 4, selectionBefore: 4..<5, selectionAfter: 5..<6)
        try session.overwrite(
            Data([0xBB]), at: 5, selectionBefore: 5..<6, selectionAfter: 6..<7, coalescing: true)
        #expect(session.isDirty)
        #expect(try bytes(session, 4..<6) == [0xAA, 0xBB])
        #expect(session.undoStack.undoCount == 1)  // coalesced into one step
        #expect(counter.changes == [.edited, .edited])

        let back = try #require(session.undo())
        #expect(back.selection == 4..<5)
        #expect(!session.isDirty)  // back at the version on disk
        #expect(try bytes(session, 4..<6) == [4, 5])
        let forward = try #require(session.redo())
        #expect(forward.selection == 6..<7 && session.isDirty)
        #expect(session.redo() == nil)
        #expect(counter.changes.count == 4)
    }

    @Test func insertsAndDeletesUndoAndRedoWithTheirSelections() throws {
        defer { cleanUp() }
        let session = try session()
        let counter = Counter()
        session.observe(counter) { counter.changes.append($0) }
        try session.replace(
            4..<4, with: Data([0xAA]), selectionBefore: 4..<5, selectionAfter: 5..<6)
        try session.replace(
            5..<5, with: Data([0xBB]), selectionBefore: 5..<6, selectionAfter: 6..<7,
            coalescing: true)
        #expect(session.length == 66 && session.undoStack.undoCount == 1)
        #expect(try bytes(session, 3..<7) == [3, 0xAA, 0xBB, 4])
        try session.replace(0..<2, with: Data(), selectionBefore: 0..<2, selectionAfter: 0..<1)
        #expect(session.length == 64 && session.isDirty)
        #expect(try bytes(session, 0..<2) == [2, 3])
        #expect(counter.changes == [.edited, .edited, .edited])

        #expect(try #require(session.undo()).selection == 0..<2)
        #expect(try #require(session.undo()).selection == 4..<5)
        #expect(!session.isDirty && session.length == 64)
        #expect(try bytes(session, 3..<6) == [3, 4, 5])
        #expect(try #require(session.redo()).selection == 6..<7)
        #expect(session.length == 66)
    }

    @Test func aMultiRangeReplaceIsOneUndoStep() throws {
        defer { cleanUp() }
        let session = try session()
        let counter = Counter()
        session.observe(counter) { counter.changes.append($0) }
        try session.replace(
            [
                RangeReplacement(2..<4, with: Data([0xAA])),
                RangeReplacement(10..<10, with: Data([0xBB])),
            ],
            selectionBefore: 2..<4, selectionAfter: 11..<11)
        #expect(session.length == 64 && session.undoStack.undoCount == 1)
        #expect(
            try bytes(session, 1..<4) == [1, 0xAA, 4]
                && (try bytes(session, 8..<11)) == [9, 0xBB, 10])
        #expect(counter.changes == [.edited])

        #expect(try #require(session.undo()).selection == 2..<4)
        #expect(!session.isDirty)
        #expect(try bytes(session, 0..<12) == Array(0..<12))
        #expect(try #require(session.redo()).selection == 11..<11)
        #expect(try bytes(session, 1..<4) == [1, 0xAA, 4])
    }

    @Test func aMultiRangeReplaceThatChangesNothingRecordsNothing() throws {
        defer { cleanUp() }
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        try session.replace(
            [RangeReplacement(8..<8, with: Data())], selectionBefore: 8..<9, selectionAfter: 8..<9)
        try session.replace([], selectionBefore: 8..<9, selectionAfter: 8..<9)
        #expect(!session.isDirty && !session.canUndo && session.folder == nil)
    }

    /// An empty range with no bytes is no edit: no step, no notice, no session folder.
    @Test func anEmptyReplaceChangesNothing() throws {
        defer { cleanUp() }
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        let counter = Counter()
        session.observe(counter) { counter.changes.append($0) }
        try session.replace(8..<8, with: Data(), selectionBefore: 8..<9, selectionAfter: 8..<9)
        #expect(!session.isDirty && !session.canUndo && counter.changes.isEmpty)
        #expect(session.folder == nil)
    }

    @Test func revertDropsTheEditsAndTheirHistory() throws {
        defer { cleanUp() }
        let session = try session()
        let counter = Counter()
        session.observe(counter) { counter.changes.append($0) }
        try session.overwrite(Data([1, 2]), at: 0, selectionBefore: 0..<1, selectionAfter: 2..<3)
        _ = session.undo()
        try session.overwrite(Data([3]), at: 9, selectionBefore: 9..<10, selectionAfter: 9..<10)
        session.revert()
        #expect(!session.isDirty && !session.canUndo && !session.canRedo)
        #expect(try bytes(session, 0..<2) == [0, 1] && (try bytes(session, 9..<10)) == [9])
        #expect(counter.changes.last == .edited && counter.changes.count == 4)
    }

    @Test func canShowTheVersionsHistoryAndTheSavedVersionReach() throws {
        defer { cleanUp() }
        let session = try session()
        let opened = session.snapshot.tree
        try session.overwrite(Data([1]), at: 0, selectionBefore: 0..<0, selectionAfter: 1..<1)
        let edited = session.snapshot.tree
        _ = session.undo()
        #expect(session.canShow(opened) && session.canShow(edited))
        try session.overwrite(Data([2]), at: 5, selectionBefore: 5..<5, selectionAfter: 6..<6)
        #expect(!session.canShow(edited))
    }

    @Test func canShowOnlyTheSavedVersionAfterARevert() throws {
        defer { cleanUp() }
        let session = try session()
        let opened = session.snapshot.tree
        try session.overwrite(Data([1]), at: 0, selectionBefore: 0..<0, selectionAfter: 1..<1)
        let edited = session.snapshot.tree
        session.revert()
        #expect(session.canShow(opened) && !session.canShow(edited))
    }

    /// Edits that can't happen change nothing: not the bytes, the history or observers.
    @Test func refusedEditsLeaveNoTrace() throws {
        defer { cleanUp() }
        let writable = try session()
        let counter = Counter()
        writable.observe(counter) { counter.changes.append($0) }
        #expect(throws: ByteSourceError.self) {
            try writable.overwrite(
                Data([1, 2]), at: 63, selectionBefore: 63..<64, selectionAfter: 63..<64)
        }
        #expect(throws: ByteSourceError.self) {
            try writable.replace(
                60..<65, with: Data(), selectionBefore: 60..<61, selectionAfter: 60..<61)
        }
        #expect(!writable.isDirty && !writable.canUndo && counter.changes.isEmpty)

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let readOnly = try session()
        #expect(readOnly.access == .readOnly(.noWritePermission))
        #expect(throws: EditorSessionError.readOnly(.noWritePermission)) {
            try readOnly.overwrite(Data([1]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        }
        #expect(throws: EditorSessionError.readOnly(.noWritePermission)) {
            try readOnly.replace(
                0..<0, with: Data([1]), selectionBefore: 0..<1, selectionAfter: 1..<2)
        }
        #expect(!readOnly.isDirty && !readOnly.canUndo)
    }

    @Test func observersAreDroppedWithTheirOwner() throws {
        defer { cleanUp() }
        let session = try session()
        var calls = 0
        var owner: Counter? = Counter()
        session.observe(owner!) { _ in calls += 1 }
        try session.overwrite(Data([1]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        owner = nil
        try session.overwrite(Data([2]), at: 1, selectionBefore: 1..<2, selectionAfter: 2..<3)
        #expect(calls == 1)
    }

    @Test func notifySkipsObserverWhoseOwnerWasReleasedByEarlierObserver() throws {
        defer { cleanUp() }
        let session = try session()
        let firstOwner = Counter()
        var secondOwner: Counter? = Counter()
        var firstCalls = 0
        var secondCalls = 0

        session.observe(firstOwner) { _ in
            firstCalls += 1
            secondOwner = nil
        }
        session.observe(secondOwner!) { _ in
            secondCalls += 1
        }

        try withExtendedLifetime(firstOwner) {
            try session.overwrite(Data([1]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        }
        #expect(firstCalls == 1 && secondCalls == 0)
    }
}
