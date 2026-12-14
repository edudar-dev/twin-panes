import Foundation
import Testing

@testable import TwinPanesCore

/// One-pass Replace All over a span (D72, docs/spec/storage.md#piece-tree-and-edit-buffer).
struct SpanWriterReplaceTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SpanWriterReplaceTests-\(UUID().uuidString)")

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// A rewrite of all of `text`, read `chunkSize` bytes at a time.
    func rewrite(of text: String, chunkSize: Int) throws -> SpanRewrite {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("file.bin")
        try Data(text.utf8).write(to: url)
        let buffer = try EditBuffer(original: ByteSource(url: url), addDirectory: folder)
        let snapshot = buffer.snapshot()
        return SpanRewrite(
            snapshot: snapshot, span: 0..<snapshot.length, add: try #require(buffer.add),
            availableSpace: nil, chunkSize: chunkSize)
    }

    /// Replaces `pattern` with `replacement` in all of `text`; returns the new text and
    /// the count.
    func replace(
        _ pattern: SearchPattern, with replacement: String, in text: String, chunkSize: Int
    ) throws -> (String, Int) {
        defer { cleanUp() }
        let rewrite = try rewrite(of: text, chunkSize: chunkSize)
        var count = 0
        let written = try rewrite.write(expectedLength: 0) { writer in
            count = try writer.replaceMatches(of: pattern, with: Data(replacement.utf8))
        }
        return (String(decoding: try rewrite.add.read(written.added), as: UTF8.self), count)
    }

    @Test func replacesMatchesThatStraddleChunks() throws {
        let pattern = try SearchPattern.text("abc", encoding: .utf8)
        let result = try replace(pattern, with: "X", in: "abc.abc.abc..abc", chunkSize: 3)
        #expect(result == ("X.X.X..X", 4))
    }

    @Test func replacesMatchesThatDontOverlapFromTheStart() throws {
        let pattern = try SearchPattern.text("aa", encoding: .utf8)
        let result = try replace(pattern, with: "b", in: "aaaaa", chunkSize: 2)
        #expect(result == ("bba", 2))
    }

    @Test func foldsCaseAsThePatternSays() throws {
        let pattern = try SearchPattern.text("ab", encoding: .utf8, ignoringCase: true)
        let result = try replace(pattern, with: "-", in: "Ab.aB.xy", chunkSize: 4)
        #expect(result == ("-.-.xy", 2))
    }

    @Test func longReplacementsGrowPastOneChunk() throws {
        let pattern = try SearchPattern.text("a", encoding: .utf8)
        let replacementLength = 1_000
        let long = String(repeating: "z", count: replacementLength)
        let result = try replace(pattern, with: long, in: "aaaa", chunkSize: 2)
        #expect(result == (String(repeating: long, count: 4), 4))
    }

    @Test func theLongestResultAllowsForEveryPossibleMatchToGrow() throws {
        defer { cleanUp() }
        let rewrite = try rewrite(of: "abcdefg", chunkSize: 4)
        let pattern = try SearchPattern.text("ab", encoding: .utf8)
        #expect(rewrite.longestResult(replacing: pattern, with: Data("wxyz".utf8)) == 13)
        #expect(rewrite.longestResult(replacing: pattern, with: Data("w".utf8)) == 7)
    }
}
