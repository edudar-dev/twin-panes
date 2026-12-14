import Foundation
import Testing

@testable import TwinPanesCore

/// Writing a span with byte edits applied (D72, docs/spec/storage.md#piece-tree-and-edit-buffer).
struct SpanWriterEditsTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SpanWriterEditsTests-\(UUID().uuidString)")

    func makeRewrite(of text: String, span: Range<UInt64>?, chunkSize: Int) throws -> SpanRewrite {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("file.bin")
        try Data(text.utf8).write(to: url)
        let buffer = try EditBuffer(original: ByteSource(url: url), addDirectory: folder)
        let snapshot = buffer.snapshot()
        return SpanRewrite(
            snapshot: snapshot, span: span ?? 0..<snapshot.length,
            add: try #require(buffer.add), availableSpace: nil, chunkSize: chunkSize)
    }

    /// Rewrites `span` of `text` (all of it by default) with `edits` applied, read
    /// `chunkSize` bytes at a time, and returns the written bytes as text.
    func apply(
        _ edits: [(Range<UInt64>, String)], to text: String, span: Range<UInt64>? = nil,
        chunkSize: Int
    ) throws -> String {
        defer { try? FileManager.default.removeItem(at: folder) }
        let rewrite = try makeRewrite(of: text, span: span, chunkSize: chunkSize)
        let replacements = edits.map { RangeReplacement($0.0, with: Data($0.1.utf8)) }
        let written = try rewrite.write(
            expectedLength: rewrite.longestResult(applying: replacements)
        ) { try $0.applyEdits(replacements) }
        return String(decoding: try rewrite.add.read(written.added), as: UTF8.self)
    }

    @Test func replacesAndKeepsTheBytesBetweenEdits() throws {
        let result = try apply([(1..<3, "XYZ"), (5..<6, "")], to: "abcdefgh", chunkSize: 100)
        #expect(result == "aXYZdegh")
    }

    @Test func anEditStraddlingChunksDropsAllItsBytes() throws {
        let result = try apply([(2..<9, "-")], to: "0123456789ab", chunkSize: 3)
        #expect(result == "01-9ab")
    }

    @Test func insertsAtAChunkBoundary() throws {
        let result = try apply([(4..<4, "|")], to: "01234567", chunkSize: 4)
        #expect(result == "0123|4567")
    }

    @Test func touchingEditsApplyInOrder() throws {
        let result = try apply(
            [(1..<2, "A"), (2..<3, "B"), (3..<3, "C")], to: "0123", chunkSize: 2)
        #expect(result == "0ABC3")
    }

    @Test func anInsertAtTheEndOfTheSpanIsWritten() throws {
        let result = try apply([(1..<2, "X"), (3..<3, "!")], to: "abc", chunkSize: 2)
        #expect(result == "aXc!")
    }

    @Test func aSpanInsideTheFileWritesOnlyTheSpan() throws {
        let result = try apply([(3..<4, "Z")], to: "0123456", span: 3..<6, chunkSize: 2)
        #expect(result == "Z45")
    }

    @Test func edgesOutOfOrderThrow() throws {
        #expect(throws: RangeReplacementError.self) {
            try apply([(4..<5, "a"), (1..<2, "b")], to: "0123456", chunkSize: 3)
        }
    }

    @Test func longestResultCountsEachGrowth() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let rewrite = try makeRewrite(of: "abcdef", span: 0..<6, chunkSize: 4)
        let edits = [
            RangeReplacement(0..<1, with: Data("xxxx".utf8)),
            RangeReplacement(2..<4, with: Data("y".utf8)),
        ]
        #expect(rewrite.longestResult(applying: edits) == 9)
    }
}
