import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
@Suite struct ZeroPieceTests {
    static let fileLength: UInt64 = 64
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ZeroPieceTests-\(UUID().uuidString)")
    let url: URL
    let original = Data(0..<UInt8(fileLength))

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("file.bin")
        try original.write(to: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    @Test func zeroingReadsThroughEveryPathWithoutAnAddBuffer() async throws {
        defer { cleanUp() }
        let buffer = EditBuffer(original: try ByteSource(url: url))
        let before = buffer.snapshot()
        try buffer.zero(8..<16)
        let snapshot = buffer.snapshot()
        let expected = Data([7]) + Data(count: 8) + Data([16])
        #expect(buffer.add == nil)
        #expect(try snapshot.read(7..<17) == expected)
        #expect(try snapshot.readSequential(7..<17) == expected)
        #expect(snapshot.modifiedRanges(in: 0..<Self.fileLength) == [8..<16])
        #expect(try before.read(8..<10) == Data([8, 9]))
        let error = await withCheckedContinuation { done in
            snapshot.prefetch(0..<Self.fileLength) { done.resume(returning: $0) }
        }
        #expect(error == nil)
        #expect(snapshot.cachedBytes(7..<17) == expected)
        let version = buffer.tree
        try buffer.zero(8..<8)
        #expect(buffer.tree.isSameVersion(as: version))
        #expect(throws: ByteSourceError.self) {
            try buffer.zero(Self.fileLength..<(Self.fileLength + 1))
        }
        #expect(buffer.tree.isSameVersion(as: version))
    }

    @Test func adjacentZeroPiecesMergeAndSlicesKeepOffsetZero() {
        defer { cleanUp() }
        let tree = PieceTree(originalLength: Self.fileLength)
            .replacing(8..<16, with: Piece(.zeros, offset: 0, length: 8))
            .replacing(16..<24, with: Piece(.zeros, offset: 0, length: 8))
        #expect(tree.pieces(in: 8..<24) == [Piece(.zeros, offset: 0, length: 16)])
        let (head, tail) = tree.split(at: 12)
        #expect(head.pieces(in: 8..<12) == [Piece(.zeros, offset: 0, length: 4)])
        #expect(tail.pieces(in: 0..<12) == [Piece(.zeros, offset: 0, length: 12)])
        #expect(tree.pieces(in: 10..<20) == [Piece(.zeros, offset: 0, length: 10)])
        #expect(head.appending(tail).isValid())
    }

    @Test func aFourGiBZeroRangeHasOnePieceAndNoAddedBytes() throws {
        defer { cleanUp() }
        let largeLength: UInt64 = 4 * 1024 * 1024 * 1024
        let tailLength: UInt64 = 16
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: largeLength)
        try file.close()
        let buffer = EditBuffer(original: try ByteSource(url: url))
        try buffer.zero(0..<largeLength)
        #expect(buffer.length == largeLength && buffer.tree.pieceCount == 1)
        #expect(buffer.add == nil)
        #expect(
            buffer.snapshot().cachedBytes((largeLength - tailLength)..<largeLength)
                == Data(count: Int(tailLength)))
    }

    @Test func zeroEditsCoalesceUndoReplayAndSave() async throws {
        defer { cleanUp() }
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        try session.zero(8..<8, selectionBefore: 8..<9, selectionAfter: 8..<9)
        #expect(session.folder == nil && !session.canUndo)
        try session.zero(8..<16, selectionBefore: 8..<16, selectionAfter: 16..<17)
        try session.zero(
            16..<24, selectionBefore: 16..<17, selectionAfter: 24..<25, coalescing: true)
        var expected = original
        expected.replaceSubrange(8..<24, with: Data(count: 16))
        #expect(session.undoStack.undoCount == 1 && session.buffer.add?.length == 0)
        #expect(session.undo()?.selection == 8..<16)
        #expect(try session.snapshot.read(0..<Self.fileLength) == original)
        #expect(session.redo()?.selection == 24..<25)
        try session.replace(
            12..<14, with: Data([0xFF]), selectionBefore: 12..<14, selectionAfter: 13..<14)
        expected.replaceSubrange(12..<14, with: Data([0xFF]))
        let folder = try #require(session.folder)
        let journal = try Data(contentsOf: folder.file(SessionJournal.fileName))
        let decoded = JournalFormat.decode(journal)
        #expect(decoded.validLength == journal.count)
        let replay = JournalFormat.replay(decoded.records, originalLength: Self.fileLength)
        let recovered = EditSnapshot(
            tree: replay.tree, original: session.buffer.original, add: session.buffer.add)
        #expect(recovered.length == session.length)
        #expect(try recovered.read(0..<recovered.length) == expected)
        try await session.save()
        #expect(try Data(contentsOf: url) == expected)
    }

    @Test func zeroSourcesCompareIndependentlyOfTheirPieceBoundaries() {
        defer { cleanUp() }
        let fragmented = PieceTree().appending(Piece(.zeros, offset: 0, length: 8))
            .appending(Piece(.zeros, offset: 0, length: 8))
        let merged = PieceTree().appending(Piece(.zeros, offset: 0, length: 16))
        #expect(SavePlan.changedRanges(from: fragmented, to: merged).isEmpty)
        let longer = PieceTree().appending(Piece(.zeros, offset: 0, length: 20))
        #expect(SessionJournal.sharedEnds(fragmented, longer) == (16, 0))
        let prefixed = PieceTree().appending(Piece(.original, offset: 0, length: 1)).appending(
            merged)
        #expect(SessionJournal.sharedEnds(fragmented, prefixed) == (0, 16))
    }

    @Test func readOnlySessionsRefuseZeroing() throws {
        defer { cleanUp() }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        #expect(throws: EditorSessionError.self) {
            try session.zero(8..<16, selectionBefore: 8..<16, selectionAfter: 8..<9)
        }
        #expect(!session.isDirty && !session.canUndo && session.folder == nil)
    }

    @Test func randomZeroInsertDeleteAndOverwriteMatchAByteModel() throws {
        defer { cleanUp() }
        let seed: UInt64 = 0x2E20_0000_0000_0001
        let editCount = 200
        let maximumAddedBytes = 4
        var rng = SplitMix64(seed: seed)
        let buffer = EditBuffer(original: try ByteSource(url: url))
        var model = original
        for step in 0..<editCount {
            let lower = Int.random(in: 0...model.count, using: &rng)
            let upper = Int.random(in: lower...model.count, using: &rng)
            let range = UInt64(lower)..<UInt64(upper)
            if step.isMultiple(of: 3) {
                try buffer.zero(range)
                model.replaceSubrange(lower..<upper, with: Data(count: upper - lower))
            } else if step % 3 == 1 {
                let count = Int.random(in: 0...maximumAddedBytes, using: &rng)
                let bytes = Data(
                    (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
                try buffer.replace(range, with: bytes)
                model.replaceSubrange(lower..<upper, with: bytes)
            } else {
                let bytes = Data(
                    (lower..<upper).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
                try buffer.overwrite(at: UInt64(lower), with: bytes)
                model.replaceSubrange(lower..<upper, with: bytes)
            }
            let snapshot = buffer.snapshot()
            let context: Comment = "seed \(seed), step \(step)"
            #expect(try snapshot.read(0..<snapshot.length) == model, context)
            #expect(try snapshot.readSequential(0..<snapshot.length) == model, context)
        }
    }
}
