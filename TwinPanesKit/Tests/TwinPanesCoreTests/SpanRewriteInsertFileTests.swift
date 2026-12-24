import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// A `ByteReading` test source that can fail or cancel at a specific offset.
private final class ScriptedByteSource: ByteReading, @unchecked Sendable {
    let data: Data
    let failAtOffset: UInt64?
    let truncateAtOffset: UInt64?
    let onRead: (@Sendable (Range<UInt64>) -> Void)?

    init(
        data: Data, failAtOffset: UInt64? = nil, truncateAtOffset: UInt64? = nil,
        onRead: (@Sendable (Range<UInt64>) -> Void)? = nil
    ) {
        self.data = data
        self.failAtOffset = failAtOffset
        self.truncateAtOffset = truncateAtOffset
        self.onRead = onRead
    }

    var length: UInt64 { UInt64(data.count) }
    func cachedBytes(_ range: Range<UInt64>) -> Data? { nil }
    func prefetch(
        _ range: Range<UInt64>,
        completion: @escaping @MainActor @Sendable (ByteSourceError?) -> Void
    ) {
        DispatchQueue.main.async { completion(nil) }
    }
    func read(_ range: Range<UInt64>) throws -> Data { try readSequential(range) }
    func readSequential(_ range: Range<UInt64>) throws -> Data {
        onRead?(range)
        if let fail = failAtOffset, range.lowerBound >= fail {
            throw ByteSourceError.readFailed(offset: range.lowerBound, errno: EIO)
        }
        if let trunc = truncateAtOffset, range.upperBound > trunc {
            let end = Int(max(range.lowerBound, trunc))
            return data[Int(range.lowerBound)..<end]
        }
        return data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

@MainActor
@Suite struct SpanRewriteInsertFileTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SpanRewriteInsertFileTests-\(UUID().uuidString)")
    let targetURL: URL
    let insertURL: URL

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        targetURL = folder.appendingPathComponent("target.bin")
        insertURL = folder.appendingPathComponent("insert.bin")
        try Data("AABBCCDD".utf8).write(to: targetURL)
        try Data((0..<100).map { UInt8($0) }).write(to: insertURL)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func makeSession(sessionsRoot: URL? = nil) throws -> EditorSession {
        try EditorSession(
            url: targetURL,
            sessionsRoot: sessionsRoot ?? folder.appendingPathComponent("Sessions"))
    }

    @Test func insertsFileInChunksAsOneUndoStepAndSavesRoundTrip() async throws {
        defer { cleanUp() }
        let session = try makeSession()
        let rewrite = try session.startSpanRewrite(of: 4..<4)
        let chunked = SpanRewrite(
            snapshot: rewrite.snapshot, span: rewrite.span, add: rewrite.add,
            availableSpace: rewrite.availableSpace, chunkSize: 17)
        let written = try chunked.writeFile(at: insertURL)
        try session.finishSpanRewrite(
            written, selectionBefore: 4..<4, selectionAfter: 104..<104)

        #expect(session.length == 108)
        #expect(session.undoStack.undoCount == 1)
        #expect(session.buffer.tree.pieceCount == 3)
        let expected = Data("AABB".utf8) + Data((0..<100).map { UInt8($0) }) + Data("CCDD".utf8)
        #expect(try session.snapshot.read(0..<108) == expected)

        // Save round-trip verifies written file on disk matches.
        try await session.save()
        #expect(!session.isDirty)
        #expect(try Data(contentsOf: targetURL) == expected)

        // Single undo restores original bytes and selection.
        let undone = try #require(session.undo())
        #expect(undone.selection == 4..<4)
        #expect(session.length == 8)
        #expect(try session.snapshot.read(0..<8) == Data("AABBCCDD".utf8))
        #expect(session.isDirty)
        try await session.save()
        #expect(try Data(contentsOf: targetURL) == Data("AABBCCDD".utf8))
    }

    @Test func crashRecoveryReplaysStreamedFileInsert() throws {
        defer { cleanUp() }
        let sessionsRoot = folder.appendingPathComponent("Sessions")
        let crashedRoot = folder.appendingPathComponent("Crashed")
        let session = try makeSession(sessionsRoot: sessionsRoot)
        let rewrite = try session.startSpanRewrite(of: 2..<6)
        let written = try rewrite.writeFile(at: insertURL)
        try session.finishSpanRewrite(
            written, selectionBefore: 2..<6, selectionAfter: 102..<102)
        try session.journal?.flush()
        let made = try #require(session.folder)
        try FileManager.default.createDirectory(at: crashedRoot, withIntermediateDirectories: true)
        let copy = crashedRoot.appendingPathComponent(made.url.lastPathComponent)
        try FileManager.default.copyItem(at: made.url, to: copy)

        let recoveredFolder = SessionFolder(url: copy)
        let recovered = try EditorSession(recovering: recoveredFolder)
        let expected = Data("AA".utf8) + Data((0..<100).map { UInt8($0) }) + Data("DD".utf8)
        #expect(recovered.wasRecovered)
        #expect(recovered.isDirty)
        #expect(recovered.length == 104)
        #expect(try recovered.snapshot.read(0..<104) == expected)
    }

    @Test func refusesEmptyFileAndNonRegularFile() throws {
        defer { cleanUp() }
        let emptyURL = folder.appendingPathComponent("empty.bin")
        try Data().write(to: emptyURL)
        let session = try makeSession()
        let rewrite = try session.startSpanRewrite(of: 0..<0)

        #expect(throws: StreamInsertError.emptyFile("empty.bin")) {
            _ = try rewrite.writeFile(at: emptyURL)
        }
        #expect(throws: ByteSourceError.notRegularFile(path: folder.path, kind: "folder")) {
            _ = try rewrite.writeFile(at: folder)
        }
        #expect(!session.isDirty && session.length == 8 && !session.canUndo)
    }

    @Test func refusesBeforeWritingWhenDiskSpaceIsInsufficient() throws {
        defer { cleanUp() }
        let session = try makeSession()
        let base = try session.startSpanRewrite(of: 0..<0)
        let tight = SpanRewrite(
            snapshot: base.snapshot, span: base.span, add: base.add, availableSpace: 50)
        #expect(throws: SpanRewriteError.notEnoughSpace(needed: 100, available: 50)) {
            _ = try tight.writeFile(at: insertURL)
        }
        #expect(base.add.length == 0)
        #expect(!session.isDirty && session.length == 8 && !session.canUndo)
    }

    @Test func cancellationAndReadFailuresLeaveSessionCoherent() throws {
        defer { cleanUp() }
        let session = try makeSession()
        let base = try session.startSpanRewrite(of: 0..<0)
        let cancellation = SearchCancellation()
        let payload = Data(repeating: 0x5A, count: 64)
        let cancelSource = ScriptedByteSource(data: payload) { range in
            if range.lowerBound >= 16 { cancellation.cancel() }
        }
        let chunked = SpanRewrite(
            snapshot: base.snapshot, span: base.span, add: base.add,
            availableSpace: nil, chunkSize: 16)
        #expect(throws: CancellationError.self) {
            _ = try chunked.writeFile(
                from: cancelSource, name: "cancel.bin", cancellation: cancellation)
        }
        #expect(!session.isDirty && session.length == 8 && !session.canUndo)

        let failSource = ScriptedByteSource(data: payload, failAtOffset: 32)
        #expect(throws: ByteSourceError.readFailed(offset: 32, errno: EIO)) {
            _ = try chunked.writeFile(from: failSource, name: "fail.bin")
        }
        #expect(!session.isDirty && session.length == 8 && !session.canUndo)

        let truncSource = ScriptedByteSource(data: payload, truncateAtOffset: 24)
        #expect(throws: ByteSourceError.truncated(expected: 32, available: 24)) {
            _ = try chunked.writeFile(from: truncSource, name: "trunc.bin")
        }
        #expect(!session.isDirty && session.length == 8 && !session.canUndo)
    }

    @Test func neverReadsMoreThanOneChunkOfTheSourceAtOnce() throws {
        defer { cleanUp() }
        let session = try makeSession()
        let base = try session.startSpanRewrite(of: 0..<0)
        let chunkSize = 16
        let largestRead = Mutex<UInt64>(0)
        let source = ScriptedByteSource(data: Data(repeating: 0x5A, count: 5 * chunkSize + 1)) {
            range in
            largestRead.withLock { $0 = max($0, range.upperBound - range.lowerBound) }
        }
        let chunked = SpanRewrite(
            snapshot: base.snapshot, span: base.span, add: base.add,
            availableSpace: nil, chunkSize: chunkSize)
        _ = try chunked.writeFile(from: source, name: "large.bin")
        #expect(largestRead.withLock { $0 } == UInt64(chunkSize))
    }

    @Test func writtenReplacingAdjustsSpanForOverwriteMode() throws {
        defer { cleanUp() }
        let session = try makeSession()
        let rewrite = try session.startSpanRewrite(of: 2..<2)
        let written = try rewrite.write(expectedLength: 3) { writer in
            try writer.append(Data("XYZ".utf8))
        }.replacing(2..<5)
        try session.finishSpanRewrite(written, selectionBefore: 2..<3, selectionAfter: 5..<6)
        #expect(session.length == 8)
        #expect(try session.snapshot.read(0..<8) == Data("AAXYZCDD".utf8))
    }
}
