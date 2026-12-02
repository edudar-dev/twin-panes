import Foundation
import Testing

@testable import TwinPanesCore

/// Line-ending conversion as one undo step through the session's span rewrite (D-j, D-l).
@MainActor
@Suite struct EditorSessionLineEndingsTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorSessionLineEndingsTests-\(UUID().uuidString)")
    let url: URL
    let littleEndianMark = Data([0xFF, 0xFE])
    /// A UTF-8 file with one of each ending, and a stray byte that isn't text.
    let mixed = Data("a\r\nb\nc\rd".utf8) + Data([0xFF])

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("file.txt")
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func session(holding bytes: Data) throws -> EditorSession {
        try bytes.write(to: url)
        return try EditorSession(url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
    }

    /// Converts the text after `markLength` bytes the way the command will: start, write
    /// (here inline), finish.
    func convert(
        _ session: EditorSession, in encoding: TextEncoding, to target: LineEnding,
        markLength: UInt64 = 0, chunkSize: Int = 3, availableSpace: UInt64? = nil
    ) throws {
        let started = try session.startSpanRewrite(of: markLength..<session.length)
        let rewrite = SpanRewrite(
            snapshot: started.snapshot, span: started.span, add: started.add,
            availableSpace: availableSpace, chunkSize: chunkSize)
        let written = try rewrite.rewriteLineEndings(in: encoding, to: target)
        try session.finishSpanRewrite(written, selectionBefore: 0..<0, selectionAfter: 0..<0)
    }

    func bytes(_ session: EditorSession) throws -> Data {
        try session.snapshot.read(0..<session.length)
    }

    @Test func conversionRewritesEveryEndingAsOneUndoStep() throws {
        defer { cleanUp() }
        let session = try session(holding: mixed)
        try convert(session, in: .utf8, to: .lf)
        #expect(try bytes(session) == Data("a\nb\nc\nd".utf8) + Data([0xFF]))
        #expect(session.undoStack.undoCount == 1)
    }

    @Test func undoRestoresTheOriginalBytesAndRedoTheConvertedOnes() throws {
        defer { cleanUp() }
        let session = try session(holding: mixed)
        try convert(session, in: .utf8, to: .crlf)
        let converted = try bytes(session)
        #expect(converted == Data("a\r\nb\r\nc\r\nd".utf8) + Data([0xFF]))
        _ = session.undo()
        #expect(try bytes(session) == mixed && !session.isDirty)
        _ = session.redo()
        #expect(try bytes(session) == converted)
    }

    @Test func theByteOrderMarkStaysWhenTheSpanStartsAfterIt() throws {
        defer { cleanUp() }
        let body = Data([0x61, 0x00, 0x0D, 0x00, 0x0A, 0x00, 0x62, 0x00, 0x0A, 0x00])
        let session = try session(holding: littleEndianMark + body)
        try convert(session, in: .utf16LittleEndian, to: .cr, markLength: 2, chunkSize: 1)
        let expected = Data([0x61, 0x00, 0x0D, 0x00, 0x62, 0x00, 0x0D, 0x00])
        #expect(try bytes(session) == littleEndianMark + expected)
    }

    @Test func savingWritesTheConvertedBytes() async throws {
        defer { cleanUp() }
        let session = try session(holding: mixed)
        try convert(session, in: .utf8, to: .lf)
        try await session.save()
        #expect(try Data(contentsOf: url) == Data("a\nb\nc\nd".utf8) + Data([0xFF]))
    }

    @Test func aCancelledConversionLeavesTheSessionUntouched() throws {
        defer { cleanUp() }
        let session = try session(holding: mixed)
        let started = try session.startSpanRewrite(of: 0..<session.length)
        let rewrite = SpanRewrite(
            snapshot: started.snapshot, span: started.span, add: started.add,
            availableSpace: nil)
        let cancellation = SearchCancellation()
        cancellation.cancel()
        #expect(throws: CancellationError.self) {
            try rewrite.rewriteLineEndings(in: .utf8, to: .lf, cancellation: cancellation)
        }
        #expect(try bytes(session) == mixed && session.undoStack.undoCount == 0)
    }

    @Test func aVolumeTooFullForTheLongestResultRefusesBeforeWriting() throws {
        defer { cleanUp() }
        let session = try session(holding: mixed)
        let tooSmall = UInt64(mixed.count) * 2 - 1
        #expect(throws: SpanRewriteError.self) {
            try convert(session, in: .utf8, to: .crlf, availableSpace: tooSmall)
        }
        #expect(try bytes(session) == mixed && session.undoStack.undoCount == 0)
    }
}
