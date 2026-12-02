import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// A small seeded generator, so a failing fuzz run can be replayed from its seed.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private let utf16LittleEndianMark: [UInt8] = [0xFF, 0xFE]
private let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]

/// Fuzzing against a model: every scalar with the bytes it stands for.
@Suite struct TextEditTranslatorFuzzTests {
    private struct Piece {
        var scalar: Unicode.Scalar
        var bytes: [UInt8]
        var isPlaceholder: Bool
    }

    private static let seeds: [UInt64] = [1, 2, 3]
    private static let fileBytes = 6_000
    private static let editsPerRun = 8
    private static let largestPartCount = 3
    private static let samplesPerCheck = 12
    private static let arbitraryByteOdds = 8
    private static let scalarPool: [Unicode.Scalar] = [
        "a", "\n", "\r", "\u{E9}", "\u{20AC}", "\u{4E2D}", "\u{1F600}", "\u{FFFD}",
    ]
    private static let insertionPool = [
        "", "a", "\r", "\n", "\r\n", "\u{E9}", "\u{20AC}", "\u{1F600}", "line\nbreak\r", "\u{FFFD}",
    ]

    private static func randomFile(
        _ encoding: TextEncoding, using rng: inout SplitMix64
    ) throws -> [UInt8] {
        var bytes = Data()
        while bytes.count < fileBytes {
            if encoding.singleByteTable != nil
                || Int.random(in: 0..<arbitraryByteOdds, using: &rng) == 0
            {
                bytes.append(UInt8.random(in: 0...UInt8.max, using: &rng))
            } else {
                let scalar = try #require(scalarPool.randomElement(using: &rng))
                bytes += (try? TextEncoder.encode(String(scalar), as: encoding)) ?? Data([0x3F])
            }
        }
        return Array(bytes)
    }

    private static func pieces(
        _ decoded: DecodedText, _ bytes: [UInt8], _ encoding: TextEncoding
    ) throws -> [Piece] {
        var unit = 0
        var offset = 0
        var placeholders = decoded.placeholders[...]
        return try decoded.text.unicodeScalars.map { scalar in
            defer { unit += scalar.utf16.count }
            let isPlaceholder = placeholders.first?.unitOffset == unit
            let count =
                isPlaceholder
                ? placeholders.removeFirst().byteCount
                : try TextEncoder.encode(String(scalar), as: encoding).count
            defer { offset += count }
            return Piece(
                scalar: scalar, bytes: Array(bytes[offset..<offset + count]),
                isPlaceholder: isPlaceholder)
        }
    }

    private static func unencodableCharacter(
        in string: String, _ encoding: TextEncoding
    )
        -> Character?
    {
        do throws(UnencodableCharacter) {
            _ = try TextEncoder.encode(string, as: encoding)
            return nil
        } catch {
            return error.character
        }
    }

    private static func string(_ pieces: [Piece]) -> String {
        String(String.UnicodeScalarView(pieces.map(\.scalar)))
    }

    private static func placeholders(_ pieces: [Piece]) -> [TextPlaceholder] {
        var unit = 0
        var found: [TextPlaceholder] = []
        for piece in pieces {
            if piece.isPlaceholder {
                found.append(TextPlaceholder(unitOffset: unit, byteCount: piece.bytes.count))
            }
            unit += piece.scalar.utf16.count
        }
        return found
    }

    /// Where each piece starts, then the end.
    private static func boundaries(_ pieces: [Piece]) -> [(unit: Int, byte: Int)] {
        pieces.reduce(into: [(0, 0)]) { result, piece in
            let last = result[result.count - 1]
            result.append((last.unit + piece.scalar.utf16.count, last.byte + piece.bytes.count))
        }
    }

    private static func expectMap(
        _ map: TextByteMap, matches pieces: [Piece], _ encoding: TextEncoding,
        using rng: inout SplitMix64, _ context: Comment
    ) {
        let text = NSString(string: string(pieces))
        let boundaries = boundaries(pieces)
        let fresh = TextByteMap(
            DecodedText(text: text as String, placeholders: placeholders(pieces)),
            encoding: encoding)
        #expect(map.unitCount == text.length && map.byteCount == boundaries.last?.byte, context)
        for _ in 0..<samplesPerCheck {
            let boundary = boundaries[Int.random(in: 0..<boundaries.count, using: &rng)]
            #expect(map.byteOffset(forUnit: boundary.unit, in: text) == boundary.byte, context)
            #expect(fresh.byteOffset(forUnit: boundary.unit, in: text) == boundary.byte, context)
            if boundary.byte < map.byteCount {
                #expect(map.unitOffset(forByte: boundary.byte, in: text) == boundary.unit, context)
                #expect(
                    fresh.unitOffset(forByte: boundary.byte, in: text) == boundary.unit, context)
            }
        }
    }

    @Test(arguments: TextEncoding.allCases)
    func translatedEditsMatchTheModel(encoding: TextEncoding) throws {
        for seed in Self.seeds {
            var rng = SplitMix64(seed: seed)
            let mark: [UInt8] =
                switch encoding {
                case .utf8: Bool.random(using: &rng) ? utf8Mark : []
                case .utf16LittleEndian: utf16LittleEndianMark
                default: []
                }
            var body = try Self.randomFile(encoding, using: &rng)
            if encoding == .utf16LittleEndian || encoding == .utf16BigEndian,
                Bool.random(using: &rng)
            {
                body.append(0x7F)
            }
            let decoded = TextDecoder.decode(Data(body), as: encoding)
            var map = TextByteMap(decoded, encoding: encoding)
            var lineStarts = LineStarts(decoded.text)
            var pieces = try Self.pieces(decoded, body, encoding)
            var file = mark + body
            let translator = TextEditTranslator(
                encoding: encoding, byteOrderMarkLength: mark.count)

            for step in 0..<Self.editsPerRun {
                let context: Comment = "\(encoding), seed \(seed), step \(step)"
                let partCount = Int.random(in: 1...Self.largestPartCount, using: &rng)
                let ends = (0..<partCount * 2).map { _ in
                    Int.random(in: 0...pieces.count, using: &rng)
                }.sorted()
                let boundaries = Self.boundaries(pieces)
                let strings = (0..<partCount).map { _ in
                    Self.insertionPool.randomElement(using: &rng) ?? ""
                }
                let replacements = (0..<partCount).map { part in
                    TextReplacement(
                        boundaries[ends[2 * part]].unit..<boundaries[ends[2 * part + 1]].unit,
                        with: strings[part])
                }
                let edit = try #require(TextEdit(replacements))
                let oldText = NSString(string: Self.string(pieces))

                let result = translator.translate(edit, in: oldText, map: map)
                let firstUnencodable = strings.lazy.compactMap { string in
                    Self.unencodableCharacter(in: string, encoding)
                }.first
                if let firstUnencodable {
                    guard case .failure(let refusal) = result else {
                        Issue.record("expected a refusal, got \(result), \(context)")
                        continue
                    }
                    #expect(refusal.character == firstUnencodable, context)
                    #expect(refusal.encoding == encoding, context)
                    continue
                }
                let byteEdits = try result.get()

                var newFile = file
                for byteEdit in byteEdits.reversed() {
                    newFile.replaceSubrange(
                        Int(byteEdit.range.lowerBound)..<Int(byteEdit.range.upperBound),
                        with: byteEdit.bytes)
                }
                var newPieces = pieces
                for part in (0..<partCount).reversed() {
                    let inserted = try strings[part].unicodeScalars.map { scalar in
                        Piece(
                            scalar: scalar,
                            bytes: Array(try TextEncoder.encode(String(scalar), as: encoding)),
                            isPlaceholder: false)
                    }
                    newPieces.replaceSubrange(ends[2 * part]..<ends[2 * part + 1], with: inserted)
                }
                #expect(newFile == mark + newPieces.flatMap(\.bytes), context)
                #expect(Array(newFile.prefix(mark.count)) == mark, context)

                let newText = NSMutableString(string: oldText as String)
                for replacement in replacements.reversed() {
                    newText.replaceCharacters(
                        in: NSRange(replacement.range), with: replacement.text)
                }
                #expect(newText as String == Self.string(newPieces), context)

                translator.apply(
                    edit, to: &map, lineStarts: &lineStarts, oldText: oldText, newText: newText)
                #expect(lineStarts == LineStarts(newText as String), context)
                Self.expectMap(map, matches: newPieces, encoding, using: &rng, context)
                (pieces, file) = (newPieces, newFile)
            }
        }
    }
}
