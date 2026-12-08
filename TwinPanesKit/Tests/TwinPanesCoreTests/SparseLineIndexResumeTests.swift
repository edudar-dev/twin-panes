import Foundation
import Testing

@testable import TwinPanesCore

extension SparseLineIndexTests {
    private static let editsPerRun = 3

    private static func resuming(
        _ previous: SparseLineIndex, firstChangedByte: UInt64?,
        as encoding: TextEncoding = .utf8, mark: Int = 0
    ) -> SparseLineScanner {
        SparseLineScanner(
            resuming: previous,
            as: EncodingDetection(encoding: encoding, byteOrderMarkLength: mark),
            firstChangedByte: firstChangedByte)
    }

    private static func finished(
        _ scanner: SparseLineScanner, over data: Data, chunk: Int = largestChunk
    ) throws -> SparseLineIndex {
        var scanner = scanner
        let source = MemoryBytes(data)
        for _ in 0...data.count where !scanner.index.isComplete {
            try scanner.scanChunk(of: source, byteCount: chunk)
        }
        return scanner.index
    }

    @Test func resumingKeepsTheCheckpointsWellBeforeTheChange() throws {
        let old = try Self.index(Data(String(repeating: "abc\n", count: 20).utf8))
        let scanner = Self.resuming(old, firstChangedByte: 16)
        // Row starts are 4 apart; the one at 16 is not decided by the bytes before 16.
        #expect(scanner.index.lastRowStart.byteOffset == 12)
        #expect(scanner.index.checkpoints == Array(old.checkpoints.prefix(4)))
        #expect(!scanner.index.isComplete)
    }

    @Test func appendingALineFeedJoinsAFinalCarriageReturn() throws {
        let old = try Self.index(Data("abc\r".utf8))
        let index = try Self.finished(
            Self.resuming(old, firstChangedByte: 4), over: Data("abc\r\n".utf8))
        #expect(index.lineEndings == LineEndingCounts(crlf: 1))
        #expect(index.visualRowCount == 2)
    }

    @Test func anIdenticalTextKeepsTheWholeIndex() throws {
        let old = try Self.index(Data("abc\r".utf8))
        let scanner = Self.resuming(old, firstChangedByte: nil)
        #expect(scanner.index == old)
    }

    @Test(arguments: [(TextEncoding.macRoman, 0), (.utf8, 3)])
    func anotherEncodingOrByteOrderMarkStartsOver(encoding: TextEncoding, mark: Int) throws {
        let old = try Self.index(Data("abcdefgh\nij".utf8))
        let scanner = Self.resuming(old, firstChangedByte: nil, as: encoding, mark: mark)
        #expect(scanner.index.checkpoints.count == 1)
        #expect(scanner.index.lastRowStart.byteOffset == UInt64(mark))
        #expect(scanner.index.encoding == encoding)
    }

    @Test func theFirstChangedByteIsWhereThePiecesDiffer() {
        let tree = PieceTree(originalLength: 10)
        let typed = Piece(.add, offset: 0, length: 2)
        #expect(tree.firstChangedByte(since: tree) == nil)
        #expect(tree.overwriting(at: 4, with: typed).firstChangedByte(since: tree) == 4)
        #expect(tree.inserting(typed, at: 10).firstChangedByte(since: tree) == 10)
        #expect(tree.removing(7..<10).firstChangedByte(since: tree) == 7)
    }

    @Test(
        arguments: [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian, .macRoman],
        seeds)
    func aResumedIndexEqualsAFreshOne(encoding: TextEncoding, seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        for _ in 0..<Self.fuzzRuns {
            var bytes = Self.randomBytes(encoding, using: &rng)
            var tree = PieceTree(originalLength: UInt64(bytes.count))
            let spacing = Int.random(in: 1...Self.spacing, using: &rng)
            var first = SparseLineScanner(
                EncodingDetection(encoding: encoding, byteOrderMarkLength: 0),
                segmentByteCount: Self.segment, checkpointByteSpacing: spacing)
            // The first edit may find the index complete or part way.
            try first.scanChunk(
                of: MemoryBytes(Data(bytes)),
                byteCount: Int.random(in: 1...(bytes.count + 1), using: &rng))
            var index = first.index
            var typed: UInt64 = 0
            // Several edits in a row, so that a resumed index is resumed again.
            for _ in 0..<Self.editsPerRun {
                let from = Int.random(in: 0...bytes.count, using: &rng)
                let end = Int.random(in: from...bytes.count, using: &rng)
                let to = Bool.random(using: &rng) ? from : end
                let added = Self.randomBytes(encoding, using: &rng).prefix(
                    Int.random(in: 0...Self.segment, using: &rng))
                let piece = Piece(.add, offset: typed, length: UInt64(added.count))
                typed += piece.length
                let edited = tree.replacing(
                    UInt64(from)..<UInt64(to), with: added.isEmpty ? nil : piece)
                bytes.replaceSubrange(from..<to, with: added)
                let changed = edited.firstChangedByte(since: tree)
                index = try Self.finished(
                    Self.resuming(index, firstChangedByte: changed, as: encoding),
                    over: Data(bytes), chunk: Int.random(in: 1...Self.largestChunk, using: &rng))
                tree = edited
                let fresh = try Self.index(Data(bytes), as: encoding, spacing: spacing)
                #expect(index == fresh, "\(bytes), edit \(from)..<\(to)")
            }
        }
    }
}
