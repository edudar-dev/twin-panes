import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private let segmentByteCount = 8
private let checkpointByteSpacing = 16

/// `data` indexed with small rows, as far as `chunks` scans of the smallest size get, or
/// to its end.
func indexedText(
    _ data: Data, as encoding: TextEncoding = .utf8, mark: Int = 0, chunks: Int? = nil
) throws -> IndexedText {
    let source = InMemoryFile(data: data)
    var scanner = SparseLineScanner(
        EncodingDetection(encoding: encoding, byteOrderMarkLength: mark),
        segmentByteCount: segmentByteCount, checkpointByteSpacing: checkpointByteSpacing)
    var scanned = 0
    while !scanner.index.isComplete, scanned < chunks ?? .max {
        try scanner.scanChunk(of: source, byteCount: 1)
        scanned += 1
    }
    return IndexedText(source: source, index: scanner.index)
}

/// Lines of 8 bytes, "line 00\n" on.
func numberedLines(_ count: Int) -> Data {
    Data((0..<count).map { String(format: "line %02d\n", $0) }.joined().utf8)
}

/// Claims more than it delivers, like a file that got shorter.
private struct ShortenedFile: ByteReading {
    let length: UInt64
    func read(_ range: Range<UInt64>) throws -> Data { Data() }
}

@Suite struct IndexedTextTests {
    private static let wrapped = Data("ab\nabcdefghij\n".utf8)

    @Test func exactRowsAreNumberedByLineWithContinuations() throws {
        let rows = try indexedText(Self.wrapped).rows(0..<4, pinned: nil)
        #expect(rows.map(\.text) == ["ab\n", "abcdefgh", "ij\n", ""])
        #expect(rows.map(\.label) == [.line(1), .line(2), .continuation, .line(3)])
        #expect(rows.map(\.bytes) == [0..<3, 3..<11, 11..<14, 14..<14])
    }

    @Test func highlightsIntersectEachVisibleRow() throws {
        var text = try indexedText(Self.wrapped)
        text.highlights = [1..<2, 8..<12]
        let rows = try text.rows(0..<4, pinned: nil)
        #expect(rows.map(\.highlights) == [[1..<2], [5..<8], [0..<1], []])
    }

    @Test func aHighlightIncludesBothUnitsOfASurrogatePair() throws {
        var text = try indexedText(Data("a😀b".utf8))
        text.highlights = [1..<5]
        let rows = try text.rows(0..<1, pinned: nil)
        #expect(rows[0].highlights == [1..<3])
    }

    @Test func anEmptyFileHasOneEmptyRow() throws {
        let rows = try indexedText(Data()).rows(0..<1, pinned: nil)
        #expect(rows.map(\.bytes) == [0..<0])
        #expect(rows.map(\.label) == [.line(1)])
    }

    @Test func aPinnedRowStartsFurtherInAndKeepsItsLabel() throws {
        let text = try indexedText(Self.wrapped)
        let exact = try text.rows(0..<3, pinned: nil)
        let pinned = try text.rows(0..<3, pinned: VirtualTextRowPosition(number: 1, start: 5))
        #expect(pinned.map(\.text) == ["ab\n", "cdefgh", "ij\n"])
        #expect(pinned.map(\.label) == exact.map(\.label))
        #expect(pinned[1].bytes == 5..<11)
        #expect(pinned[1].id != exact[1].id)
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func utf16RowsLeaveOutTheByteOrderMark(encoding: TextEncoding) throws {
        let data = try #require("\u{FEFF}ab\ncd".data(using: encoding.foundationEncoding))
        let text = try indexedText(data, as: encoding, mark: 2)
        let rows = try text.rows(0..<2, pinned: nil)
        #expect(rows.map(\.text) == ["ab\n", "cd"])
        #expect(rows.map(\.bytes) == [2..<8, 8..<12])
        #expect(text.extent.textBytes == 2..<12)
        let window = try text.rows(around: 0, before: 1, after: 2)
        #expect(window.rows.map(\.text) == ["ab\n", "cd"])
        #expect(window.window == VirtualTextRowWindow(rowStarts: [2, 8], end: 12))
    }

    @Test func rowsAroundAByteNeedNoIndexAndHaveNoNumbers() throws {
        let text = try indexedText(numberedLines(20), chunks: 0)
        let answer = try text.rows(around: 83, before: 2, after: 3)
        #expect(answer.rows.map(\.text) == (8...12).map { String(format: "line %02d\n", $0) })
        #expect(answer.rows.allSatisfy { $0.label == .pending })
        #expect(
            answer.window == VirtualTextRowWindow(rowStarts: [64, 72, 80, 88, 96], end: 104))
    }

    @Test func rowsAroundTheEndOfATextEndingALineIncludeTheEmptyRow() throws {
        let answer = try indexedText(numberedLines(2)).rows(around: 16, before: 1, after: 2)
        #expect(answer.rows.map(\.text) == ["line 01\n", ""])
        #expect(answer.window == VirtualTextRowWindow(rowStarts: [8, 16], end: 16))
    }

    @Test func aByteIsPlacedOnlyWhereTheIndexHasBeen() throws {
        let data = numberedLines(20)
        // Each scan of the smallest size settles one of these rows.
        let partial = try indexedText(data, chunks: 3)
        #expect(
            try partial.position(holding: 9) == VirtualTextRowPosition(number: 1, start: 8))
        #expect(try partial.position(holding: 100) == nil)
        #expect(
            try indexedText(data).position(holding: 100)
                == VirtualTextRowPosition(number: 12, start: 96))
    }

    @Test(arguments: [
        (UInt64(0)..<5, "a€b"), (0..<3, "a\u{FFFD}\u{FFFD}"), (2..<5, "\u{FFFD}\u{FFFD}b"),
    ])
    func copiedTextReplacesWhatAnEndCuts(bytes: Range<UInt64>, copied: String) throws {
        #expect(try indexedText(Data("a€b".utf8)).string(in: bytes) == copied)
    }

    @Test(arguments: [
        (UInt64(2)..<5, "a\u{FFFD}"), (3..<8, "\u{FFFD}bc"), (3..<4, "\u{FFFD}"),
    ])
    func copiedUTF16KeepsToTheTextsCodeUnits(bytes: Range<UInt64>, copied: String) throws {
        let data = try #require("\u{FEFF}abc".data(using: .utf16LittleEndian))
        let text = try indexedText(data, as: .utf16LittleEndian, mark: 2)
        #expect(try text.string(in: bytes) == copied)
    }

    @Test func aShortenedFileFailsEveryRead() throws {
        var text = try indexedText(numberedLines(20))
        text = IndexedText(source: ShortenedFile(length: 160), index: text.index)
        #expect(throws: ByteSourceError.self) { try text.rows(0..<2, pinned: nil) }
        #expect(throws: ByteSourceError.self) {
            try text.rows(around: 80, before: 1, after: 1)
        }
        #expect(throws: ByteSourceError.self) { try text.position(holding: 80) }
        #expect(throws: ByteSourceError.self) { try text.string(in: 0..<8) }
    }
}
