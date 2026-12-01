import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct LineEndingsTests {
    private static let seeds: [UInt64] = [1, 2, 3, 4]
    private static let fuzzRuns = 50
    private static let fuzzTextUnits = 60
    private static let largestChunk = 7
    /// Units the fuzzed texts are made of: endings, an ordinary letter, and in UTF-16 the
    /// units whose bytes hold an LF or CR byte in the other half.
    private static let unitPool: [UInt16] = [0x0A, 0x0D, 0x61, 0x0A0D, 0x0D0A, 0x0A00, 0x0D00]

    private static func count(_ bytes: Data, as encoding: TextEncoding) -> LineEndingCounts {
        var counter = LineEndingCounter(encoding: encoding)
        counter.add(bytes)
        return counter.counts
    }

    private static func rewrite(
        _ bytes: Data, as encoding: TextEncoding, to target: LineEnding
    ) -> Data {
        var rewriter = LineEndingRewriter(encoding: encoding, to: target)
        return rewriter.rewrite(bytes) + rewriter.finish()
    }

    /// Written apart from `CodeUnitLayout`, so a byte order mistake there can't cancel out.
    private static func encode(_ units: [UInt16], _ encoding: TextEncoding) -> Data {
        Data(
            units.flatMap { unit in
                let low = UInt8(truncatingIfNeeded: unit)
                switch encoding {
                case .utf16LittleEndian: return [low, UInt8(unit >> 8)]
                case .utf16BigEndian: return [UInt8(unit >> 8), low]
                default: return [low]
                }
            })
    }

    @Test func countsEachKindInAMixedFile() {
        let counts = Self.count(Data("a\nb\r\nc\rd\ne\n".utf8), as: .utf8)
        #expect(counts == LineEndingCounts(lf: 3, crlf: 1, cr: 1))
        #expect(counts.isMixed)
        #expect(counts.dominant == .lf)
    }

    @Test func dominantIsTheMostCommonKind() {
        let counts = Self.count(Data("a\r\nb\r\nc\n".utf8), as: .windowsLatin1)
        #expect(counts.dominant == .crlf)
    }

    @Test func textWithoutEndingsIsLFAndNotMixed() {
        let counts = Self.count(Data("abc".utf8), as: .utf8)
        #expect(counts == LineEndingCounts())
        #expect(counts.dominant == .lf)
        #expect(!counts.isMixed)
    }

    @Test func crlfSplitAcrossChunksCountsOnce() {
        var counter = LineEndingCounter(encoding: .utf8)
        counter.add(Data("a\r".utf8))
        #expect(counter.counts == LineEndingCounts(cr: 1))
        counter.add(Data("\nb".utf8))
        #expect(counter.counts == LineEndingCounts(crlf: 1))
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func utf16CountsWholeUnitsOnly(_ encoding: TextEncoding) {
        let bytes = Self.encode([0x0A0D, 0x61, 0x0D0A, 0x0A], encoding)
        var counter = LineEndingCounter(encoding: encoding)
        counter.add(bytes.prefix(3))
        counter.add(bytes.dropFirst(3))
        #expect(counter.counts == LineEndingCounts(lf: 1))
    }

    @Test func rewriteTouchesOnlyLineEndings() {
        let bytes = Data([0xFF, 0x0D, 0x0A, 0xC3, 0x0D, 0x61, 0x0A, 0xE2, 0x82])
        let rewritten = Self.rewrite(bytes, as: .utf8, to: .lf)
        #expect(rewritten == Data([0xFF, 0x0A, 0xC3, 0x0A, 0x61, 0x0A, 0xE2, 0x82]))
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func utf16RewriteWritesTwoByteUnitsAndKeepsAnOddByte(_ encoding: TextEncoding) {
        let bytes = Self.encode([0x61, 0x0D, 0x0A, 0x0A0D], encoding) + Data([0x0D])
        let rewritten = Self.rewrite(bytes, as: encoding, to: .cr)
        #expect(rewritten == Self.encode([0x61, 0x0D, 0x0A0D], encoding) + Data([0x0D]))
    }

    private static let targets: [(LineEnding, units: [UInt16])] = [
        (.lf, [0x0A]), (.crlf, [0x0D, 0x0A]), (.cr, [0x0D]),
    ]

    /// The brute-force model: walks the whole text's units at once, CR LF taken as a pair.
    private static func model(
        _ units: [UInt16], to target: [UInt16]
    ) -> (counts: LineEndingCounts, rewritten: [UInt16]) {
        var counts = LineEndingCounts()
        var rewritten: [UInt16] = []
        var rest = units[...]
        while let unit = rest.popFirst() {
            switch unit {
            case 0x0D where rest.first == 0x0A:
                rest.removeFirst()
                counts.crlf += 1
            case 0x0D: counts.cr += 1
            case 0x0A: counts.lf += 1
            default:
                rewritten.append(unit)
                continue
            }
            rewritten += target
        }
        return (counts, rewritten)
    }

    @Test(arguments: [TextEncoding.utf8, .windowsLatin1, .utf16LittleEndian, .utf16BigEndian])
    func chunkedCountsAndRewritesMatchTheModel(_ encoding: TextEncoding) throws {
        let isUTF16 = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
        let pool = Self.unitPool.filter { isUTF16 || $0 <= UInt8.max }
        for seed in Self.seeds {
            var rng = SplitMix64(seed: seed)
            for run in 0..<Self.fuzzRuns {
                let units = try (0..<Self.fuzzTextUnits).map { _ in
                    try #require(pool.randomElement(using: &rng))
                }
                let oddByte = isUTF16 && Bool.random(using: &rng) ? Data([0x0D]) : Data()
                let bytes = Self.encode(units, encoding) + oddByte
                let target = try #require(Self.targets.randomElement(using: &rng))
                var counter = LineEndingCounter(encoding: encoding)
                var rewriter = LineEndingRewriter(encoding: encoding, to: target.0)
                var rewritten = Data()
                var start = 0
                while start < bytes.count {
                    let end = min(
                        bytes.count, start + Int.random(in: 1...Self.largestChunk, using: &rng))
                    counter.add(bytes[start..<end])
                    rewritten += rewriter.rewrite(bytes[start..<end])
                    start = end
                }
                rewritten += rewriter.finish()
                let expected = Self.model(units, to: target.units)
                let context: Comment = "seed \(seed), run \(run)"
                #expect(counter.counts == expected.counts, context)
                #expect(rewritten == Self.encode(expected.rewritten, encoding) + oddByte, context)
            }
        }
    }
}
