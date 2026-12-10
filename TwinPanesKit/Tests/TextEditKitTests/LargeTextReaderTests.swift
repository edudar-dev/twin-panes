import Foundation
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

private let lines = Data("one\r\ntwo\r\nthree\n".utf8)

@Suite @MainActor final class LargeTextReaderTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("LargeTextReaderTests-\(UUID().uuidString)")
    /// Suspend either to hold a reading back before its content is made, or before it is
    /// indexed.
    private let preparing = DispatchQueue(label: "LargeTextReaderTests.preparing")
    private let indexing = OperationQueue()
    private var contentChanges = 0
    private var progressChanges = 0

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func makeReader(
        detect: LargeTextReader.Detection? = nil
    ) -> LargeTextReader {
        let indexer = BackgroundLineIndexer(queue: indexing)
        let reader =
            detect.map { LargeTextReader(indexer: indexer, queue: preparing, detect: $0) }
            ?? LargeTextReader(indexer: indexer, queue: preparing)
        reader.onContentChange = { [weak self] in self?.contentChanges += 1 }
        reader.onProgressChange = { [weak self] in self?.progressChanges += 1 }
        return reader
    }

    private func file(_ data: Data) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        return url
    }

    private func buffer(_ data: Data) throws -> EditBuffer {
        EditBuffer(original: try ByteSource(url: try file(data)))
    }

    private func version(of buffer: EditBuffer, outsideRewrites: Int = 0) -> LargeTextVersion {
        LargeTextVersion(
            snapshot: buffer.snapshot(), buffer: buffer, outsideRewrites: outsideRewrites)
    }

    private func version(_ data: Data) throws -> LargeTextVersion {
        version(of: try buffer(data))
    }

    /// Returns once what was asked of the preparing queue has reached the main actor.
    private func prepared() async {
        await withCheckedContinuation { done in
            preparing.async { DispatchQueue.main.async { done.resume() } }
        }
    }

    /// Likewise for the indexing runs.
    private func indexed() async {
        await withCheckedContinuation { done in
            indexing.addBarrierBlock { DispatchQueue.main.async { done.resume() } }
        }
    }

    private func settle() async {
        await prepared()
        await indexed()
    }

    private func firstRow(of content: LargeTextContent) async throws -> String? {
        try await withCheckedThrowingContinuation { done in
            content.rows(0..<1, pinned: nil) { done.resume(with: $0.map(\.first?.text)) }
        }
    }

    @Test func aTextIsIndexedIntoTheContentItMakes() async throws {
        let reader = makeReader()
        reader.read(try version(lines), as: nil)
        #expect(reader.content == nil)
        await settle()
        let content = try #require(reader.content)
        #expect(try await firstRow(of: content) == "one\r\n")
        #expect(content.extent.isComplete)
        #expect(content.extent.lineCount == 4)
        #expect(reader.encoding == .utf8)
        #expect(reader.isComplete)
        #expect(reader.scannedFraction == 1)
        #expect(reader.lineEndings == LineEndingCounts(lf: 1, crlf: 2, cr: 0))
        #expect(reader.failure == nil)
        #expect(contentChanges == 1)
        #expect(progressChanges > 0)
    }

    @Test func theEncodingIsPickedFromTheSampleAlone() async throws {
        let sample = Data(repeating: UInt8(ascii: "a"), count: EncodingDetector.sampleByteCount)
        let reader = makeReader()
        reader.read(try version(sample + Data([0xE9, 0x0A])), as: nil)
        await settle()
        #expect(reader.encoding == .utf8)
    }

    @Test func anOverrideReadsTheTextAsThatEncoding() async throws {
        let reader = makeReader()
        reader.read(try version(Data("é\n".utf8)), as: .isoLatin1)
        await settle()
        #expect(reader.encoding == .isoLatin1)
        let content = try #require(reader.content)
        #expect(try await firstRow(of: content) == "Ã©\n")
    }

    @Test func theEncodingIsPickedOffTheMainThread() async throws {
        let wasOnMain = Mutex<Bool?>(nil)
        let reader = makeReader { _, _ in
            wasOnMain.withLock { $0 = Thread.isMainThread }
            return EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        }
        reader.read(try version(lines), as: nil)
        await settle()
        #expect(wasOnMain.withLock { $0 } == false)
    }

    @Test func aReadingSupersededWhileBeingMadeNeverArrives() async throws {
        let reader = makeReader()
        let version = try version(lines)
        preparing.suspend()
        reader.read(version, as: .utf8)
        reader.read(version, as: .isoLatin1)
        preparing.resume()
        await settle()
        #expect(contentChanges == 1)
        #expect(reader.encoding == .isoLatin1)
    }

    @Test func anotherReadingEndsTheLastOnesIndexing() async throws {
        let reader = makeReader()
        let version = try version(lines)
        indexing.isSuspended = true
        reader.read(version, as: .utf8)
        await prepared()
        let first = try #require(reader.content)
        let progressBefore = progressChanges
        preparing.suspend()
        reader.read(version, as: .isoLatin1)
        indexing.isSuspended = false
        await indexed()
        #expect(!first.extent.isComplete)
        #expect(progressChanges == progressBefore)
        preparing.resume()
        await settle()
        #expect(reader.content !== first)
        #expect(reader.isComplete)
    }

    @Test func stoppingDropsAReadingBeingMade() async throws {
        let reader = makeReader()
        preparing.suspend()
        reader.read(try version(lines), as: nil)
        reader.stop()
        preparing.resume()
        await settle()
        #expect(reader.content == nil)
        #expect(contentChanges == 0)
    }

    @Test func stoppingEndsTheIndexing() async throws {
        let reader = makeReader()
        indexing.isSuspended = true
        reader.read(try version(lines), as: nil)
        await prepared()
        let progressBefore = progressChanges
        reader.stop()
        indexing.isSuspended = false
        await indexed()
        #expect(reader.content != nil)
        #expect(!reader.isComplete)
        #expect(progressChanges == progressBefore)
    }

    @Test func aFailedDetectionLeavesNoContentUntilAnotherReading() async throws {
        let failing = Mutex(false)
        let failure = ByteSourceError.readFailed(offset: 0, errno: EIO)
        let reader = makeReader { _, _ in
            if failing.withLock({ $0 }) { throw failure }
            return EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        }
        let version = try version(lines)
        reader.read(version, as: nil)
        await settle()
        failing.withLock { $0 = true }
        reader.read(version, as: nil)
        await settle()
        #expect(reader.content == nil)
        #expect(reader.failure as? ByteSourceError == failure)
        #expect(!reader.isComplete)
        #expect(reader.lineEndings == nil)
        failing.withLock { $0 = false }
        reader.read(version, as: nil)
        await settle()
        #expect(reader.failure == nil)
        #expect(reader.isComplete)
    }

    @Test func anotherReadingForgetsTheLastOnesFailureAtOnce() async throws {
        let failing = Mutex(true)
        let reader = makeReader { _, _ in
            if failing.withLock({ $0 }) { throw ByteSourceError.readFailed(offset: 0, errno: EIO) }
            return EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        }
        let version = try version(lines)
        reader.read(version, as: nil)
        await settle()
        failing.withLock { $0 = false }
        preparing.suspend()
        reader.read(version, as: nil)
        #expect(reader.failure == nil)
        preparing.resume()
    }

    @Test func anIndexingFailureIsReported() async throws {
        let url = try file(lines)
        let buffer = EditBuffer(original: try ByteSource(url: url))
        try Data().write(to: url)
        let reader = makeReader()
        reader.read(version(of: buffer), as: .utf8)
        await settle()
        guard case .truncated = reader.failure as? ByteSourceError else {
            Issue.record("\(String(describing: reader.failure))")
            return
        }
        #expect(reader.content != nil)
        #expect(!reader.isComplete)
    }

    /// Long enough for several checkpoints.
    private static let longLineCount = 50_000
    private static let longText = Data(String(repeating: "line\n", count: longLineCount).utf8)

    /// Reads `buffer` to the end, then reads `next` with its indexing held back, so that the
    /// content has only what was kept.
    private func reread(
        _ buffer: EditBuffer, then next: () throws -> LargeTextVersion
    ) async throws -> (LargeTextReader, LargeTextContent) {
        let reader = makeReader()
        reader.read(version(of: buffer), as: .utf8)
        await settle()
        indexing.isSuspended = true
        reader.read(try next(), as: .utf8)
        await prepared()
        return (reader, try #require(reader.content))
    }

    @Test func anEditedVersionKeepsTheRowsBeforeTheEdit() async throws {
        let buffer = try buffer(Self.longText)
        let (reader, content) = try await reread(buffer) {
            try buffer.overwrite(at: buffer.length - 3, with: Data("\n".utf8))
            return version(of: buffer)
        }
        #expect(content.extent.rowCount > 0)
        #expect(!content.extent.isComplete)
        indexing.isSuspended = false
        await indexed()
        #expect(reader.isComplete)
        #expect(content.extent.lineCount == UInt64(Self.longLineCount + 2))
    }

    @Test func aResumedIndexReportsTheKeptShareBeforeItsFirstUpdate() async throws {
        let buffer = try buffer(Self.longText)
        let (reader, content) = try await reread(buffer) {
            try buffer.overwrite(at: buffer.length - 3, with: Data("\n".utf8))
            return version(of: buffer)
        }
        let kept = Double(content.extent.indexedEnd) / Double(buffer.length)
        #expect(kept > 0)
        #expect(reader.scannedFraction == kept)
        indexing.isSuspended = false
    }

    @Test func anUnchangedVersionOpensOnItsCompleteIndex() async throws {
        let buffer = try buffer(Self.longText)
        let (reader, content) = try await reread(buffer) { version(of: buffer) }
        indexing.isSuspended = false
        #expect(content.extent.isComplete)
        #expect(reader.scannedFraction == 1)
    }

    @Test func aReloadedBufferIsIndexedFromTheStart() async throws {
        let (_, content) = try await reread(try buffer(Self.longText)) {
            try version(Self.longText)
        }
        indexing.isSuspended = false
        #expect(content.extent.rowCount == 0)
    }

    @Test func anOutsideRewriteIsIndexedFromTheStart() async throws {
        let buffer = try buffer(Self.longText)
        let (_, content) = try await reread(buffer) { version(of: buffer, outsideRewrites: 1) }
        indexing.isSuspended = false
        #expect(content.extent.rowCount == 0)
    }
}
