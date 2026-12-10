import Foundation
import Testing

@testable import TwinPanesCore

/// The scanner against a plain model of the rows, over random bytes and chunk sizes.
extension SparseLineIndexTests {
    static let seeds: [UInt64] = [1, 2, 3, 4]
    static let fuzzRuns = 100
    private static let fuzzPieces = 40

    /// Every row, found the plain way: the lines first, then each long one cut up.
    static func referenceRows(
        _ bytes: [UInt8], _ encoding: TextEncoding, mark: Int,
        segment: Int = SparseLineIndexTests.segment
    ) -> (rows: [SparseLineIndex.Checkpoint], endings: LineEndingCounts) {
        let size = encoding == .utf16LittleEndian || encoding == .utf16BigEndian ? 2 : 1
        func unit(_ at: Int) -> Int? {
            guard at + size <= bytes.count else { return nil }
            if size == 1 { return Int(bytes[at]) }
            let (first, second) = (Int(bytes[at]), Int(bytes[at + 1]))
            return encoding == .utf16BigEndian ? first << 8 | second : second << 8 | first
        }
        func isInsideCharacter(_ at: Int, from start: Int) -> Bool {
            if size == 2 {
                guard let low = unit(at), let high = unit(at - size) else { return false }
                return (0xDC00...0xDFFF).contains(low) && (0xD800...0xDBFF).contains(high)
            }
            guard encoding == .utf8 else { return false }
            return (max(start, at - 3)..<at).contains { lead in
                let length = [0xC0, 0xE0, 0xF0, 0xF8].filter { Int(bytes[lead]) >= $0 }.count
                return Int(bytes[lead]) < 0xF8 && at - lead <= length
                    && bytes[(lead + 1)...at].allSatisfy { $0 & 0xC0 == 0x80 }
            }
        }
        var rows: [SparseLineIndex.Checkpoint] = []
        var endings = LineEndingCounts()
        var (lineStart, line) = (mark, 0)
        while true {
            var end = lineStart
            while end < bytes.count, unit(end) != 0x0A, unit(end) != 0x0D { end += size }
            end = min(end, bytes.count)
            var rowStart = lineStart
            repeat {
                rows.append(
                    .init(
                        byteOffset: UInt64(rowStart), logicalLine: UInt64(line),
                        visualRow: UInt64(rows.count), lineStartByte: UInt64(lineStart),
                        crlfCount: endings.crlf, crCount: endings.cr))
                guard end - rowStart > segment else { break }
                var cut = rowStart + segment
                while isInsideCharacter(cut, from: rowStart) { cut -= size }
                rowStart = cut
            } while true
            guard end < bytes.count else { return (rows, endings) }
            if unit(end) == 0x0A {
                endings.lf += 1
                lineStart = end + size
            } else if unit(end + size) == 0x0A {
                endings.crlf += 1
                lineStart = end + 2 * size
            } else {
                endings.cr += 1
                lineStart = end + size
            }
            line += 1
        }
    }

    /// Random bytes rich in line endings, multi-unit characters and broken ones.
    static func randomBytes(
        _ encoding: TextEncoding, using rng: inout SplitMix64
    ) -> [UInt8] {
        let units: [UInt16] = [0x0A, 0x0D, 0x61, 0xD83D, 0xDE00, 0x0A0D, 0x0D00, 0x000A]
        let utf8: [[UInt8]] = [
            [0x0A], [0x0D], [0x61], [0x62], Array("é".utf8), Array("€".utf8), Array("😀".utf8),
            [0x80], [0xE2, 0x82], [0xF0],
        ]
        var bytes: [UInt8] = []
        for _ in 0..<Int.random(in: 0...fuzzPieces, using: &rng) {
            switch encoding {
            case .utf16LittleEndian, .utf16BigEndian:
                let unit = units.randomElement(using: &rng)!
                let pair = [UInt8(truncatingIfNeeded: unit), UInt8(unit >> 8)]
                bytes += encoding == .utf16LittleEndian ? pair : pair.reversed()
            default:
                bytes += utf8.randomElement(using: &rng)!
            }
        }
        if Bool.random(using: &rng) { bytes.append(0x0A) }  // An odd byte in UTF-16.
        return bytes
    }

    @Test(
        arguments: [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian, .macRoman],
        seeds)
    func rowsMatchTheReferenceInAnyChunkSize(encoding: TextEncoding, seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        for _ in 0..<Self.fuzzRuns {
            let mark = Bool.random(using: &rng) ? 2 : 0
            let bytes =
                [UInt8](repeating: 0x0A, count: mark) + Self.randomBytes(encoding, using: &rng)
            let chunk = Int.random(in: 1...Self.largestChunk, using: &rng)
            let index = try Self.index(Data(bytes), as: encoding, mark: mark, chunk: chunk)
            let expected = Self.referenceRows(bytes, encoding, mark: mark)
            #expect(index.checkpoints == expected.rows, "\(bytes), chunk \(chunk)")
            #expect(index.lastRowStart == expected.rows.last)
            #expect(index.lineEndings == expected.endings)
        }
    }
}
