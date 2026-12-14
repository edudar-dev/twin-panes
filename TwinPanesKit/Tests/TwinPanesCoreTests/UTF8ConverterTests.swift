import Foundation
import Testing

@testable import TwinPanesCore

/// Re-encoding text as UTF-8 while keeping undecodable bytes (D70, docs/spec/editors.md#editable-text-mode).
struct UTF8ConverterTests {
    static let sourceEncodings = TextEncoding.allCases.filter { $0 != .utf8 }
    static let chunkSizes = Array(1...9)
    static let fuzzSeeds: [UInt64] = Array(0..<150)

    struct Case: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let encoding: TextEncoding
        let source: Data
        let expected: Data
    }

    static func encoded(_ text: String, _ encoding: TextEncoding) -> Data {
        // Fixtures hold only characters their encoding holds.
        (try? TextEncoder.encode(text, as: encoding)) ?? Data()
    }

    static let cases: [Case] = {
        let undefinedInCP1252 = Data([0x81, 0x8D, 0x8F, 0x90, 0x9D])
        let unitD800: [TextEncoding: Data] = [
            .utf16LittleEndian: Data([0x00, 0xD8]), .utf16BigEndian: Data([0xD8, 0x00]),
        ]
        let loneLow: [TextEncoding: Data] = [
            .utf16LittleEndian: Data([0x00, 0xDC]), .utf16BigEndian: Data([0xDC, 0x00]),
        ]
        var cases = [
            Case(
                testDescription: "CP1252 keeps its undefined bytes", encoding: .windowsLatin1,
                source: encoded("café “q” ", .windowsLatin1) + undefinedInCP1252,
                expected: Data("café “q” ".utf8) + undefinedInCP1252),
            Case(
                testDescription: "Latin-1", encoding: .isoLatin1,
                source: encoded("café ÿ", .isoLatin1), expected: Data("café ÿ".utf8)),
            Case(
                testDescription: "Mac Roman", encoding: .macRoman,
                source: encoded("café ∑", .macRoman), expected: Data("café ∑".utf8)),
        ]
        for encoding in [TextEncoding.utf16LittleEndian, .utf16BigEndian] {
            cases += [
                Case(
                    testDescription: "\(encoding) with an emoji pair", encoding: encoding,
                    source: encoded("a😀é", encoding), expected: Data("a😀é".utf8)),
                Case(
                    testDescription: "\(encoding) keeps a lone high surrogate", encoding: encoding,
                    source: unitD800[encoding]! + encoded("x", encoding),
                    expected: unitD800[encoding]! + Data("x".utf8)),
                Case(
                    testDescription: "\(encoding) keeps a lone low surrogate", encoding: encoding,
                    source: encoded("x", encoding) + loneLow[encoding]!,
                    expected: Data("x".utf8) + loneLow[encoding]!),
                Case(
                    testDescription: "\(encoding) keeps a high surrogate before another",
                    encoding: encoding,
                    source: unitD800[encoding]! + encoded("😀", encoding),
                    expected: unitD800[encoding]! + Data("😀".utf8)),
                Case(
                    testDescription: "\(encoding) keeps an odd trailing byte", encoding: encoding,
                    source: encoded("ab", encoding) + Data([0xC3]),
                    expected: Data("ab".utf8) + Data([0xC3])),
                Case(
                    testDescription: "\(encoding) keeps a high surrogate at the end",
                    encoding: encoding, source: encoded("a", encoding) + unitD800[encoding]!,
                    expected: Data("a".utf8) + unitD800[encoding]!),
            ]
        }
        for encoding in sourceEncodings {
            let text = "a\r\nb\rc\nd\r\n"
            cases.append(
                Case(
                    testDescription: "\(encoding) keeps CR, LF and CRLF", encoding: encoding,
                    source: encoded(text, encoding), expected: Data(text.utf8)))
        }
        return cases
    }()

    /// The converter's output for `source` fed `chunkSize` bytes at a time.
    static func convert(_ source: Data, from encoding: TextEncoding, chunkSize: Int) throws -> Data
    {
        var converter = try UTF8Converter(from: encoding)
        var output = Data()
        for start in stride(from: 0, to: source.count, by: chunkSize) {
            output += converter.convert(source[start..<min(start + chunkSize, source.count)])
        }
        return output + converter.finish()
    }

    /// The expected UTF-8, built character by character from `TextDecoder`'s reading of
    /// `source`: each character's UTF-8, each placeholder's own bytes.
    static func model(_ source: Data, as encoding: TextEncoding) -> Data {
        let decoded = TextDecoder.decode(source, as: encoding)
        let placeholders = Dictionary(
            uniqueKeysWithValues: decoded.placeholders.map { ($0.unitOffset, $0.byteCount) })
        let bytesPerUnit = encoding.singleByteTable == nil ? 2 : 1
        let units = Array(decoded.text.utf16)
        var (output, unit, byte) = (Data(), 0, source.startIndex)
        while unit < units.count {
            if let count = placeholders[unit] {
                output += source[byte..<byte + count]
                (unit, byte) = (unit + 1, byte + count)
            } else if UTF16.isLeadSurrogate(units[unit]), unit + 1 < units.count {
                output += Data(String(decoding: units[unit...unit + 1], as: UTF16.self).utf8)
                (unit, byte) = (unit + 2, byte + 2 * bytesPerUnit)
            } else {
                output += Data(String(decoding: [units[unit]], as: UTF16.self).utf8)
                (unit, byte) = (unit + 1, byte + bytesPerUnit)
            }
        }
        return output
    }

    @Test(arguments: cases, chunkSizes)
    func convertsAtEveryChunkSize(_ example: Case, chunkSize: Int) throws {
        #expect(
            try Self.convert(example.source, from: example.encoding, chunkSize: chunkSize)
                == example.expected)
    }

    @Test(arguments: cases)
    func convertsInOneChunk(_ example: Case) throws {
        #expect(
            try Self.convert(example.source, from: example.encoding, chunkSize: 1 << 20)
                == example.expected)
    }

    @Test func refusesUTF8() {
        #expect(throws: UTF8ConversionError.alreadyUTF8) { try UTF8Converter(from: .utf8) }
    }

    @Test(arguments: sourceEncodings) func anEmptyInputGivesNothing(_ encoding: TextEncoding) throws
    {
        #expect(try Self.convert(Data(), from: encoding, chunkSize: 4).isEmpty)
    }

    @Test(arguments: sourceEncodings, fuzzSeeds)
    func randomBytesMatchTheModelAtRandomChunkSizes(
        _ encoding: TextEncoding, seed: UInt64
    ) throws {
        var rng = SplitMix64(seed: seed)
        let source = Self.randomBytes(in: encoding, using: &rng)
        let chunkSize = Int.random(in: 1...40, using: &rng)
        let result = try Self.convert(source, from: encoding, chunkSize: chunkSize)
        #expect(result == Self.model(source, as: encoding), "seed \(seed), chunk \(chunkSize)")
    }

    /// Reading the result as UTF-8 gives the source's text and placeholders, except where
    /// kept UTF-16 placeholder bytes meet other bytes (the type's documentation).
    @Test(arguments: sourceEncodings, fuzzSeeds)
    func theResultReadsAsTheSourceTextWhereNoUTF16BytesAreKept(
        _ encoding: TextEncoding, seed: UInt64
    ) throws {
        var rng = SplitMix64(seed: seed)
        let source = Self.randomBytes(in: encoding, using: &rng)
        let before = TextDecoder.decode(source, as: encoding)
        guard encoding.singleByteTable != nil || before.placeholders.isEmpty else { return }
        let result = try Self.convert(source, from: encoding, chunkSize: 5)
        #expect(TextDecoder.decode(result, as: .utf8) == before, "seed \(seed)")
    }

    private static let characterPool: [Character] = Array(
        "abc \r\n\té€“”∑ÿ中😀\u{10FFFF}\u{FFFD}\u{0}")

    /// Valid text mixed with raw bytes and, in UTF-16, lone surrogate units.
    static func randomBytes(in encoding: TextEncoding, using rng: inout SplitMix64) -> Data {
        var bytes = Data()
        for _ in 0..<Int.random(in: 0...60, using: &rng) {
            switch Int.random(in: 0..<10, using: &rng) {
            case 0..<7:
                let character = characterPool.randomElement(using: &rng) ?? "a"
                bytes += (try? TextEncoder.encode(String(character), as: encoding)) ?? Data([0x41])
            case 7 where encoding.singleByteTable == nil:
                let unit = UInt16.random(in: 0xD800...0xDFFF, using: &rng)
                let (high, low) = (UInt8(unit >> 8), UInt8(truncatingIfNeeded: unit))
                bytes += encoding == .utf16BigEndian ? Data([high, low]) : Data([low, high])
            default:
                bytes += Data(
                    (0..<Int.random(in: 1...3, using: &rng)).map { _ in
                        .random(in: 0...255, using: &rng)
                    })
            }
        }
        return bytes
    }
}
