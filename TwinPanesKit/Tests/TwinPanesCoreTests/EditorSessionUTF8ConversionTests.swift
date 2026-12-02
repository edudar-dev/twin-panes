import Foundation
import Testing

@testable import TwinPanesCore

/// Convert to UTF-8 as one undo step through the session's span rewrite (D-h, D-l).
@MainActor
@Suite struct EditorSessionUTF8ConversionTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorSessionUTF8ConversionTests-\(UUID().uuidString)")
    let url: URL
    let cp1252 = UTF8ConverterTests.encoded("café “q” \r\n", .windowsLatin1) + Data([0x81, 0x9D])
    let littleEndianMark = Data([0xFF, 0xFE])

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("file.txt")
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func session(holding bytes: Data) throws -> EditorSession {
        try bytes.write(to: url)
        return try EditorSession(url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
    }

    /// Converts the whole file the way the command will: start, write off the main actor's
    /// work (here inline), finish.
    func convert(
        _ session: EditorSession, from detection: EncodingDetection, chunkSize: Int = 4,
        cancellation: SearchCancellation = .init()
    ) throws {
        let started = try session.startSpanRewrite(of: 0..<session.length)
        let rewrite = SpanRewrite(
            snapshot: started.snapshot, span: started.span, add: started.add,
            availableSpace: nil, chunkSize: chunkSize)
        let written = try rewrite.convertToUTF8(from: detection, cancellation: cancellation)
        let end = session.length
        try session.finishSpanRewrite(written, selectionBefore: 0..<0, selectionAfter: end..<end)
    }

    func bytes(_ session: EditorSession) throws -> Data {
        try session.snapshot.read(0..<session.length)
    }

    var cp1252Detection: EncodingDetection {
        EncodingDetection(encoding: .windowsLatin1, byteOrderMarkLength: 0)
    }

    var expectedFromCP1252: Data { Data("café “q” \r\n".utf8) + Data([0x81, 0x9D]) }

    @Test func conversionReplacesTheBytesAsOneUndoStep() throws {
        defer { cleanUp() }
        let session = try session(holding: cp1252)
        try convert(session, from: cp1252Detection)
        #expect(try bytes(session) == expectedFromCP1252)
        #expect(session.undoStack.undoCount == 1)
    }

    @Test func undoRestoresTheOriginalBytesAndRedoTheConvertedOnes() throws {
        defer { cleanUp() }
        let session = try session(holding: cp1252)
        try convert(session, from: cp1252Detection)
        _ = session.undo()
        #expect(try bytes(session) == cp1252 && !session.isDirty)
        _ = session.redo()
        #expect(try bytes(session) == expectedFromCP1252)
    }

    @Test func savingWritesTheConvertedBytes() async throws {
        defer { cleanUp() }
        let session = try session(holding: cp1252)
        try convert(session, from: cp1252Detection)
        try await session.save()
        #expect(try Data(contentsOf: url) == expectedFromCP1252)
    }

    @Test func theByteOrderMarkIsDropped() throws {
        defer { cleanUp() }
        let source = littleEndianMark + UTF8ConverterTests.encoded("a😀\n", .utf16LittleEndian)
        let session = try session(holding: source)
        try convert(
            session, from: EncodingDetection(encoding: .utf16LittleEndian, byteOrderMarkLength: 2),
            chunkSize: 1)
        #expect(try bytes(session) == Data("a😀\n".utf8))
    }

    @Test func aFileOfOnlyAByteOrderMarkBecomesEmpty() throws {
        defer { cleanUp() }
        let session = try session(holding: littleEndianMark)
        try convert(
            session, from: EncodingDetection(encoding: .utf16LittleEndian, byteOrderMarkLength: 2))
        #expect(session.length == 0 && session.undoStack.undoCount == 1)
    }

    @Test func anEmptyFileMakesNoUndoStep() throws {
        defer { cleanUp() }
        let session = try session(holding: Data())
        try convert(session, from: cp1252Detection)
        #expect(session.length == 0 && session.undoStack.undoCount == 0)
    }

    @Test func aCancelledConversionLeavesTheSessionUntouched() throws {
        defer { cleanUp() }
        let session = try session(holding: cp1252)
        let cancellation = SearchCancellation()
        cancellation.cancel()
        #expect(throws: CancellationError.self) {
            try convert(session, from: cp1252Detection, cancellation: cancellation)
        }
        #expect(try bytes(session) == cp1252)
        #expect(session.undoStack.undoCount == 0 && !session.isDirty)
    }

    @Test func utf8IsRefusedAndLeavesTheSessionUntouched() throws {
        defer { cleanUp() }
        let session = try session(holding: Data("abc".utf8))
        #expect(throws: UTF8ConversionError.alreadyUTF8) {
            try convert(session, from: EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
        }
        #expect(session.undoStack.undoCount == 0)
    }

    @Test(arguments: UTF8ConverterTests.sourceEncodings, [1, 3, 64])
    func aFileOfManyChunksMatchesTheModel(_ encoding: TextEncoding, chunkSize: Int) throws {
        defer { cleanUp() }
        var rng = SplitMix64(seed: UInt64(chunkSize))
        var source = Data()
        for _ in 0..<40 { source += UTF8ConverterTests.randomBytes(in: encoding, using: &rng) }
        let session = try session(holding: source)
        try convert(
            session, from: EncodingDetection(encoding: encoding, byteOrderMarkLength: 0),
            chunkSize: chunkSize)
        #expect(try bytes(session) == UTF8ConverterTests.model(source, as: encoding))
    }
}
