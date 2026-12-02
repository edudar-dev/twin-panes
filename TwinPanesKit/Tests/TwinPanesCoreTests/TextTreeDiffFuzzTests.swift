import Foundation
import Testing

@testable import TwinPanesCore

/// Random files and edit histories in every encoding: whatever two versions are compared,
/// decoding the window and splicing it in must give the whole new version's text.
@Suite struct TextTreeDiffFuzzTests {
    static let runsPerEncoding = 150
    static let smallFileTokenCount = 120
    static let longFileTokenCount = 6_000
    static let editCountLimit = 6
    static let editTokenCountLimit = 12

    private static func bytes(of unit: UInt16, _ encoding: TextEncoding) -> [UInt8] {
        let pair = [UInt8(unit >> 8), UInt8(unit & 0xFF)]
        return encoding == .utf16BigEndian ? pair : pair.reversed()
    }

    /// Valid and invalid sequences with every kind of line ending; `lineEndingWeight` in 0...1
    /// is how often a token is a line ending.
    private static func tokens(
        _ count: Int, _ encoding: TextEncoding, lineEndingWeight: Double, _ rng: inout SplitMix64
    ) -> [UInt8] {
        var out: [UInt8] = []
        for _ in 0..<count {
            let isLineEnding = Double.random(in: 0..<1, using: &rng) < lineEndingWeight
            switch encoding {
            case .utf8:
                let lineEndings: [[UInt8]] = [[0x0A], [0x0D], [0x0D, 0x0A]]
                let others: [[UInt8]] = [
                    [0x61], [0xC3, 0xA9], [0xE2, 0x82, 0xAC], [0xF0, 0x9F, 0x98, 0x80],
                    [0xE2, 0x82],
                    [0x80], [0xFF],
                ]
                out += (isLineEnding ? lineEndings : others).randomElement(using: &rng)!
            case .utf16LittleEndian, .utf16BigEndian:
                let others: [UInt16] = [0x61, 0x20AC, 0xD83D, 0xDE00, 0xFFFE]
                let lineEndings: [[UInt16]] = [[0x0A], [0x0D], [0x0D, 0x0A]]
                let units =
                    isLineEnding
                    ? lineEndings.randomElement(using: &rng)! : [others.randomElement(using: &rng)!]
                out += units.flatMap { bytes(of: $0, encoding) }
                if Int.random(in: 0..<20, using: &rng) == 0 {
                    out.append(UInt8.random(in: 0...255, using: &rng))
                }
            case .windowsLatin1, .isoLatin1, .macRoman:
                let lineEndings: [UInt8] = [0x0A, 0x0D]
                out.append(
                    isLineEnding
                        ? lineEndings.randomElement(using: &rng)!
                        : [0x61, 0x81, 0xE9, 0x00].randomElement(using: &rng)!)
                if !isLineEnding && Bool.random(using: &rng) {
                    out.append(UInt8.random(in: 0...255, using: &rng))
                }
            }
        }
        return out
    }

    private static func byteOrderMark(_ encoding: TextEncoding, _ rng: inout SplitMix64) -> [UInt8]
    {
        guard Bool.random(using: &rng) else { return [] }
        switch encoding {
        case .utf8: return [0xEF, 0xBB, 0xBF]
        case .utf16LittleEndian: return [0xFF, 0xFE]
        case .utf16BigEndian: return [0xFE, 0xFF]
        default: return []
        }
    }

    /// Edits the buffer at random, returning each version in order; some steps go back to an earlier one.
    private static func history(
        of buffer: EditBuffer, from textStart: UInt64, _ encoding: TextEncoding,
        _ rng: inout SplitMix64
    ) throws -> [EditSnapshot] {
        var versions = [buffer.snapshot()]
        var trees = [buffer.tree]
        for _ in 0..<Int.random(in: 1...editCountLimit, using: &rng) {
            let length = buffer.length
            if Int.random(in: 0..<4, using: &rng) == 0 {
                buffer.restore(trees.randomElement(using: &rng)!)
            } else {
                let lower = UInt64.random(in: textStart...length, using: &rng)
                let upper = UInt64.random(in: lower...min(length, lower + 60), using: &rng)
                let count = Int.random(in: 0...editTokenCountLimit, using: &rng)
                let inserted = tokens(count, encoding, lineEndingWeight: 0.3, &rng)
                if Bool.random(using: &rng), UInt64(inserted.count) <= length - lower {
                    try buffer.overwrite(at: lower, with: Data(inserted))
                } else {
                    try buffer.replace(lower..<upper, with: Data(inserted))
                }
            }
            trees.append(buffer.tree)
            versions.append(buffer.snapshot())
        }
        return versions
    }

    @Test(arguments: TextEncoding.allCases, [UInt64(1), 2, 3])
    func windowDecodePlusSpliceEqualsWholeDecode(encoding: TextEncoding, seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        let fixture = try DiffFixture()
        for _ in 0..<Self.runsPerEncoding {
            let isLongFile = Int.random(in: 0..<10, using: &rng) == 0
            let mark = Self.byteOrderMark(encoding, &rng)
            let weight = isLongFile ? 0.0005 : 0.25
            let file =
                mark
                + Self.tokens(
                    isLongFile
                        ? Self.longFileTokenCount
                        : Int.random(in: 0...Self.smallFileTokenCount, using: &rng), encoding,
                    lineEndingWeight: weight, &rng)
            let textStart = UInt64(mark.count)
            let versions = try Self.history(
                of: fixture.buffer(file), from: textStart, encoding, &rng)
            let diff = TextTreeDiff(encoding: encoding, byteOrderMarkLength: mark.count)
            let oracle = DiffOracle(encoding: encoding, byteOrderMarkLength: textStart)
            for _ in 0..<3 {
                let (old, new) = (
                    versions.randomElement(using: &rng)!, versions.randomElement(using: &rng)!
                )
                try oracle.verify(diff.change(from: old, to: new), from: old, to: new)
            }
        }
    }
}
