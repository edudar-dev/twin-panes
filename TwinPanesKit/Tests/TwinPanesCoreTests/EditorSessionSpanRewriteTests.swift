import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
@Suite struct EditorSessionSpanRewriteTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorSessionSpanRewriteTests-\(UUID().uuidString)")
    let url: URL
    let fileLength = 64
    let span: Range<UInt64> = 8..<40

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("file.bin")
        try Data((0..<fileLength).map { UInt8($0) }).write(to: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func session() throws -> EditorSession {
        try EditorSession(url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
    }

    /// Writes the span's bytes inverted.
    func invertSpan(_ rewrite: SpanRewrite) throws -> SpanRewrite.Written {
        try rewrite.write(expectedLength: UInt64(span.count)) { writer in
            try writer.forEachSpanChunk { try writer.append(Data($0.map { ~$0 })) }
        }
    }

    @Test func startingARewriteProtectsTheFileFirst() throws {
        defer { cleanUp() }
        let session = try session()
        let rewrite = try session.startSpanRewrite(of: span)
        #expect(session.folder != nil && rewrite.add === session.buffer.add)
    }

    @Test func aFinishedRewriteIsOneUndoStepAndOnePiece() throws {
        defer { cleanUp() }
        let session = try session()
        let written = try invertSpan(session.startSpanRewrite(of: span))
        try session.finishSpanRewrite(written, selectionBefore: span, selectionAfter: span)
        #expect(session.undoStack.undoCount == 1 && session.buffer.tree.pieceCount == 3)
        #expect(Array(try session.snapshot.read(span)) == span.map { ~UInt8($0) })

        #expect(try #require(session.undo()).selection == span)
        #expect(!session.isDirty)
    }

    @Test func aRewriteOfAnEditedVersionIsRefused() throws {
        defer { cleanUp() }
        let session = try session()
        let written = try invertSpan(session.startSpanRewrite(of: span))
        try session.replace(
            0..<1, with: Data([0xFF]), selectionBefore: 0..<1, selectionAfter: 1..<1)
        #expect(throws: SpanRewriteError.fileEdited) {
            try session.finishSpanRewrite(written, selectionBefore: span, selectionAfter: span)
        }
        #expect(session.undoStack.undoCount == 1)
        #expect(Array(try session.snapshot.read(span)) == span.map { UInt8($0) })
    }
}
