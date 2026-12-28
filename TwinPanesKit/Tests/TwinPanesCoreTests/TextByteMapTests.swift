import Foundation
import Testing

@testable import TwinPanesCore

/// The brute-force model: the text's scalars, each with the bytes it stands for.
private typealias ModelText = [(scalar: Unicode.Scalar, byteCount: Int)]

@Suite struct TextByteMapTests {
    private static let fuzzStride = 8
    private static let seeds: [UInt64] = [1, 2, 3, 4]
    private static let fuzzTextBytes = 200
    private static let editsPerRun = 40
    private static let largestInsertedBytes = 24
    /// One byte in this many, in UTF-8 and UTF-16, is arbitrary rather than a valid character.
    private static let arbitraryByteOdds = 8
    private static let scalarPool: [Unicode.Scalar] = [
        "a", "\n", "\u{E9}", "\u{20AC}", "\u{4E2D}", "\u{1F600}", "\u{FFFD}",
    ]

    /// Random bytes in `encoding`, decoded: valid characters mixed with arbitrary bytes, so
    /// the text has placeholders wherever the encoding has invalid input.
    private static func randomText(
        _ encoding: TextEncoding, bytes count: Int, using rng: inout SplitMix64
    ) throws -> DecodedText {
        var bytes = Data()
        while bytes.count < count {
            if encoding.singleByteTable != nil
                || Int.random(in: 0..<arbitraryByteOdds, using: &rng) == 0
            {
                bytes.append(UInt8.random(in: 0...UInt8.max, using: &rng))
            } else {
                let scalar = try #require(scalarPool.randomElement(using: &rng))
                bytes += try TextEncoder.encode(String(scalar), as: encoding)
            }
        }
        return TextDecoder.decode(bytes, as: encoding)
    }

    private static func model(_ decoded: DecodedText, _ encoding: TextEncoding) throws -> ModelText
    {
        var unit = 0
        var placeholders = decoded.placeholders[...]
        return try decoded.text.unicodeScalars.map { scalar in
            defer { unit += scalar.utf16.count }
            guard placeholders.first?.unitOffset == unit else {
                return (scalar, try TextEncoder.encode(String(scalar), as: encoding).count)
            }
            return (scalar, placeholders.removeFirst().byteCount)
        }
    }

    /// Where each scalar starts, then the end.
    private static func boundaries(_ model: ModelText) -> [(unit: Int, byte: Int)] {
        model.reduce(into: [(0, 0)]) { result, element in
            let last = result[result.count - 1]
            result.append((last.unit + element.scalar.utf16.count, last.byte + element.byteCount))
        }
    }

    private static func text(_ model: ModelText) -> NSString {
        NSString(string: String(String.UnicodeScalarView(model.map(\.scalar))))
    }

    private static func expect(_ map: TextByteMap, matches model: ModelText, _ context: Comment) {
        let (text, boundaries) = (text(model), boundaries(model))
        #expect(map.unitCount == text.length, context)
        #expect(map.byteCount == boundaries[boundaries.count - 1].byte, context)
        let positions = boundaries.flatMap { [$0.unit, $0.unit] }
        let expected = boundaries.flatMap { [$0.byte, $0.byte] }
        #expect(map.byteOffsets(forSortedUnits: positions, in: text) == expected, context)
        for (index, boundary) in boundaries.enumerated() {
            let byte = map.byteOffset(forUnit: boundary.unit, in: text)
            #expect(byte == boundary.byte, "unit \(boundary.unit), \(context)")
            let nextByte =
                index + 1 < boundaries.count ? boundaries[index + 1].byte : boundary.byte + 1
            for byte in boundary.byte..<nextByte {
                let unit = map.unitOffset(forByte: byte, in: text)
                #expect(unit == boundary.unit, "byte \(byte), \(context)")
            }
        }
    }

    @Test(arguments: TextEncoding.allCases)
    func queriesMatchTheModel(encoding: TextEncoding) throws {
        for seed in Self.seeds {
            var rng = SplitMix64(seed: seed)
            let decoded = try Self.randomText(encoding, bytes: Self.fuzzTextBytes, using: &rng)
            let map = TextByteMap(decoded, encoding: encoding, checkpointStride: Self.fuzzStride)
            Self.expect(map, matches: try Self.model(decoded, encoding), "seed \(seed)")
        }
    }

    @Test(arguments: TextEncoding.allCases)
    func editsKeepQueriesMatchingTheModel(encoding: TextEncoding) throws {
        for seed in Self.seeds {
            var rng = SplitMix64(seed: seed)
            let decoded = try Self.randomText(encoding, bytes: Self.fuzzTextBytes, using: &rng)
            var map = TextByteMap(decoded, encoding: encoding, checkpointStride: Self.fuzzStride)
            var model = try Self.model(decoded, encoding)
            for step in 0..<Self.editsPerRun {
                let ends = (0..<2).map { _ in Int.random(in: 0...model.count, using: &rng) }
                    .sorted()
                let insertedBytes = Int.random(in: 0...Self.largestInsertedBytes, using: &rng)
                let inserted = try Self.randomText(encoding, bytes: insertedBytes, using: &rng)
                let boundaries = Self.boundaries(model)
                model.replaceSubrange(ends[0]..<ends[1], with: try Self.model(inserted, encoding))
                let units = boundaries[ends[0]].unit..<boundaries[ends[1]].unit
                map.replace(units: units, with: inserted, in: Self.text(model))
                Self.expect(map, matches: model, "seed \(seed), step \(step)")
            }
        }
    }
}
