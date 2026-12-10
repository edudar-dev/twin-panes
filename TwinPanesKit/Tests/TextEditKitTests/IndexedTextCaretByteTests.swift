import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// A combining mark and a surrogate pair, then a CR LF line, then an empty last one.
private let text = Data("e\u{301}😀x\r\ncd\n".utf8)

private func indexed(
    _ data: Data, as encoding: TextEncoding = .utf8, byteOrderMarkLength: Int = 0
) throws -> IndexedText {
    var scanner = SparseLineScanner(
        EncodingDetection(encoding: encoding, byteOrderMarkLength: byteOrderMarkLength))
    let source = InMemoryFile(data: data)
    while !scanner.index.isComplete { try scanner.scanChunk(of: source) }
    return IndexedText(source: source, index: scanner.index)
}

private func caret(_ line: Int, _ column: Int = 1, in text: IndexedText) throws -> UInt64? {
    try text.caretByte(at: LineColumn(line: line, column: column))
}

@Suite struct IndexedTextCaretByteTests {
    @Test func theColumnCountsCharacters() throws {
        let text = try indexed(text)
        #expect(try caret(1, in: text) == 0)
        #expect(try caret(1, 2, in: text) == 3)
        #expect(try caret(1, 3, in: text) == 7)
        #expect(try caret(2, 2, in: text) == 11)
    }

    @Test func aColumnPastTheLineStopsBeforeItsEnding() throws {
        let text = try indexed(text)
        #expect(try caret(1, .max, in: text) == 8)
        #expect(try caret(2, .max, in: text) == 12)
    }

    @Test func aLinePastTheLastIsTheLast() throws {
        #expect(try caret(.max, 5, in: try indexed(text)) == 13)
        #expect(try caret(9, 2, in: try indexed(Data("ab\ncd".utf8))) == 4)
    }

    @Test func aByteOrderMarkIsNotAColumn() throws {
        let marked = try indexed(Data([0xEF, 0xBB, 0xBF]) + text, byteOrderMarkLength: 3)
        #expect(try caret(1, 2, in: marked) == 6)
    }

    @Test func columnsAreFoundInUTF16() throws {
        let data = try #require("a😀\nbc".data(using: .utf16BigEndian))
        let text = try indexed(data, as: .utf16BigEndian)
        #expect(try caret(1, 3, in: text) == 6)
        #expect(try caret(2, 2, in: text) == 10)
    }

    @Test func aLineNotYetIndexedHasNoCaret() throws {
        let scanner = SparseLineScanner(
            EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
        let unscanned = IndexedText(source: InMemoryFile(data: text), index: scanner.index)
        #expect(try caret(1, in: unscanned) == nil)
        #expect(try caret(2, in: unscanned) == nil)
    }

    @Test func aColumnFarAlongALongLineStopsAtACharacterWithinTheScanLimit() throws {
        // Three bytes a character, so the limit falls inside one.
        let width = 3
        let long = try indexed(
            Data(String(repeating: "€", count: LineColumn.scanLimit).utf8))
        let limit = LineColumn.scanLimit / width * width
        #expect(try caret(1, .max, in: long) == UInt64(limit))
    }
}
