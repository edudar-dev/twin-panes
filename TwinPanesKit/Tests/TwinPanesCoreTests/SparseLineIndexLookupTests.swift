import Foundation
import Synchronization
import Testing

@testable import TwinPanesCore

/// Records the reads and the longest range asked for.
private final class MeasuredBytes: ByteReading {
    let data: Data
    let longestRead = Mutex<Int>(0)
    let readCount = Mutex<Int>(0)
    init(_ data: Data) { self.data = data }
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        longestRead.withLock { $0 = max($0, range.count) }
        readCount.withLock { $0 += 1 }
        return data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

extension SparseLineIndexTests {
    /// Lines "ab", a long one of 40 bytes, and "z".
    private static let longLineText = Data("ab\r\n\(String(repeating: "x", count: 40))\nz".utf8)

    @Test func aRowHasItsBytesAndLineEnding() throws {
        let index = try Self.index(Self.longLineText, spacing: Self.spacing)
        let source = MemoryBytes(Self.longLineText)
        let first = try #require(try index.row(0, in: source))
        #expect(first.byteRange == 0..<4)
        #expect(first.ending == .crlf)
        let last = try #require(try index.row(index.visualRowCount - 1, in: source))
        #expect(last.byteRange == 45..<46)
        #expect(last.ending == nil)
        #expect(try index.row(index.visualRowCount, in: source) == nil)
    }

    @Test func aRangeOfRowsAcrossCheckpointsIsReadOnce() throws {
        let index = try Self.index(Self.longLineText, spacing: Self.segment)
        let source = MeasuredBytes(Self.longLineText)
        let rows = try index.rows(1..<6, in: source)
        #expect(rows.map(\.start.visualRow) == [1, 2, 3, 4, 5])
        #expect(rows.map(\.start.logicalLine) == [1, 1, 1, 1, 1])
        #expect(source.readCount.withLock { $0 } == 1)
    }

    @Test func anOffsetFarIntoALongLineKnowsWhereTheLineBegan() throws {
        let index = try Self.index(Self.longLineText, spacing: Self.segment)
        let source = MemoryBytes(Self.longLineText)
        let row = try #require(try index.row(containing: 40, in: source))
        #expect(row.start.logicalLine == 1)
        #expect(row.start.visualRow == 5)
        #expect(row.start.lineStartByte == 4)
        #expect(row.byteRange == 36..<45)
        let atEnd = try index.row(containing: source.length, in: source)
        #expect(atEnd?.start == index.lastRowStart)
        #expect(try index.row(containing: source.length + 1, in: source) == nil)
    }

    @Test func aLineStartGivesItsFirstRow() throws {
        let index = try Self.index(Self.longLineText, spacing: Self.spacing)
        let source = MemoryBytes(Self.longLineText)
        #expect(try index.lineStart(2, in: source)?.visualRow == 6)
        #expect(try index.lineStart(2, in: source)?.byteOffset == 45)
        #expect(try index.lineStart(3, in: source) == nil)
    }

    @Test func nothingAtOrPastTheFrontierHasARow() throws {
        let data = Data("a\nb\ncdefghijklmnop".utf8)
        var scanner = SparseLineScanner(
            EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0),
            segmentByteCount: Self.segment)
        let source = MemoryBytes(data)
        try scanner.scanChunk(of: source, byteCount: 1)
        let (index, frontier) = (scanner.index, scanner.index.lastRowStart)
        #expect(frontier.logicalLine == 2)
        #expect(try index.row(frontier.visualRow, in: source) == nil)
        #expect(try index.row(containing: frontier.byteOffset, in: source) == nil)
        #expect(try index.lineStart(frontier.logicalLine, in: source) == frontier)
        #expect(try index.row(containing: frontier.byteOffset - 1, in: source) != nil)
    }

    @Test func aTextShorterThanTheIndexedOneThrows() throws {
        let index = try Self.index(Self.longLineText, spacing: Self.spacing)
        let shrunk = MemoryBytes(Self.longLineText.prefix(10))
        #expect(throws: ByteSourceError.self) { try index.row(2, in: shrunk) }
        #expect(throws: ByteSourceError.self) { try index.rows(0..<3, in: shrunk) }
        #expect(throws: ByteSourceError.self) { _ = try index.row(containing: 50, in: shrunk) }
    }

    @Test(arguments: ["short\n", "x"])
    func aLookupReadsAtMostOneCheckpointSpan(piece: String) throws {
        let data = Data(String(repeating: piece, count: 500).utf8)
        let index = try Self.index(data, spacing: Self.spacing)
        let source = MeasuredBytes(data)
        for offset in 0...source.length {
            let row = try #require(try index.row(containing: offset, in: source))
            _ = try index.row(row.start.visualRow, in: source)
            _ = try index.lineStart(row.start.logicalLine, in: source)
        }
        let span = Self.spacing + Self.segment + 2 + VisualRowRule.lookaheadByteCount
        #expect(source.longestRead.withLock { $0 } <= span)
    }

    /// Bytes, an offset and where showing should start for it, with 8-byte segments.
    @Test(arguments: [
        (Array("ab\ncd".utf8), TextEncoding.utf8, 4, 3),
        (Array("ab\r\ncd".utf8), .utf8, 3, 0),
        (Array("0123456789ab\r\n".utf8), .utf8, 13, 11),
        (Array("0123456789😀".utf8), .utf8, 12, 10),
        (Array("0123456789".utf8), .utf8, 10, 9),
        (
            [0x61, 0, 0x62, 0, 0x63, 0, 0x64, 0, 0x65, 0, 0x3D, 0xD8, 0x00, 0xDE],
            .utf16LittleEndian, 13, 10
        ),
    ])
    func showingStartsAtALineOrCharacterStart(
        bytes: [UInt8], encoding: TextEncoding, offset: Int, expected: Int
    ) throws {
        let index = try Self.index(Data(bytes), as: encoding)
        let start = try index.approximateRowStart(
            atOrBefore: UInt64(offset), in: MemoryBytes(Data(bytes)))
        #expect(start == UInt64(expected))
    }

    private static let largestSpacing = 24
    private static let mostScans = 8  // Few enough that some runs stop part way.

    /// The reference's row `number` of a text of `length` bytes.
    private static func referenceRow(
        _ rows: [SparseLineIndex.Checkpoint], _ number: Int, length: Int
    ) -> SparseLineIndex.Row {
        let start = rows[number]
        guard number + 1 < rows.count else {
            return .init(start: start, byteRange: start.byteOffset..<UInt64(length), ending: nil)
        }
        let next = rows[number + 1]
        let ending: LineEnding? =
            next.logicalLine == start.logicalLine
            ? nil
            : next.crlfCount > start.crlfCount
                ? .crlf : next.crCount > start.crCount ? .cr : .lf
        return .init(start: start, byteRange: start.byteOffset..<next.byteOffset, ending: ending)
    }

    @Test(
        arguments: [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian, .macRoman],
        seeds)
    func lookupsMatchTheReference(encoding: TextEncoding, seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        let unit = CodeUnitLayout(encoding).size
        for _ in 0..<Self.fuzzRuns {
            let mark = Bool.random(using: &rng) ? 2 : 0
            let bytes =
                [UInt8](repeating: 0x0A, count: mark) + Self.randomBytes(encoding, using: &rng)
            let source = MemoryBytes(Data(bytes))
            var scanner = SparseLineScanner(
                EncodingDetection(encoding: encoding, byteOrderMarkLength: mark),
                segmentByteCount: Self.segment,
                checkpointByteSpacing: Int.random(in: 1...Self.largestSpacing, using: &rng))
            for _ in 0..<Int.random(in: 1...Self.mostScans, using: &rng) {
                try scanner.scanChunk(
                    of: source, byteCount: Int.random(in: 1...Self.largestChunk, using: &rng))
            }
            let index = scanner.index
            let rows = Self.referenceRows(bytes, encoding, mark: mark).rows
            let known = index.isComplete ? rows.count : Int(index.lastRowStart.visualRow)
            let context: Comment = "\(bytes), mark \(mark)"
            for number in 0...rows.count {
                let expected =
                    number < known ? Self.referenceRow(rows, number, length: bytes.count) : nil
                #expect(try index.row(UInt64(number), in: source) == expected, context)
            }
            let lower = Int.random(in: 0...rows.count, using: &rng)
            let upper = Int.random(in: lower...(rows.count + 1), using: &rng)
            let ranged = (min(lower, known)..<min(upper, known)).map {
                Self.referenceRow(rows, $0, length: bytes.count)
            }
            #expect(
                try index.rows(UInt64(lower)..<UInt64(upper), in: source) == ranged, context)
            for offset in 0...(bytes.count + 1) {
                let number = rows.lastIndex { $0.byteOffset <= offset } ?? 0
                let expected =
                    number < known && offset <= bytes.count
                    ? Self.referenceRow(rows, number, length: bytes.count) : nil
                #expect(try index.row(containing: UInt64(offset), in: source) == expected, context)
                let aligned = mark + (max(mark, min(offset, bytes.count)) - mark) / unit * unit
                let lineStart = Int(rows.last { $0.lineStartByte <= aligned }!.lineStartByte)
                let shown = Int(
                    try index.approximateRowStart(atOrBefore: UInt64(offset), in: source))
                if aligned - lineStart <= Self.segment {
                    #expect(shown == lineStart, context)
                } else {
                    #expect((aligned - Self.segment...aligned) ~= shown, context)
                }
            }
            for line in 0...index.logicalLineCount {
                let expected =
                    line < index.logicalLineCount ? rows.first { $0.logicalLine == line } : nil
                #expect(try index.lineStart(line, in: source) == expected, context)
            }
        }
    }
}
