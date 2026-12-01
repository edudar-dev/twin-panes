import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct EncodingDetectorTests {
    private let accentedText = "caf\u{E9} na\u{EF}ve r\u{E9}sum\u{E9}\n"

    private func detect(_ bytes: [UInt8]) throws -> EncodingDetection {
        try EncodingDetector.detect(MemoryBytes(Data(bytes)))
    }

    private func detect(_ text: String, as encoding: String.Encoding) throws -> TextEncoding {
        let data = try #require(text.data(using: encoding))
        return try EncodingDetector.detect(MemoryBytes(data)).encoding
    }

    private static let byteOrderMarks: [([UInt8], TextEncoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    @Test(arguments: byteOrderMarks)
    func byteOrderMarkDecides(mark: [UInt8], encoding: TextEncoding) throws {
        let detection = try detect(mark + [0x41, 0x00, 0xE9])
        #expect(detection == .init(encoding: encoding, byteOrderMarkLength: mark.count))
    }

    @Test func validUTF8IsUTF8() throws {
        #expect(try detect(accentedText, as: .utf8) == .utf8)
    }

    /// Foundation answers ISO Latin-1 for bytes without CP1252's 0x80–0x9F characters.
    @Test func invalidUTF8IsReadAsASingleByteEncoding() throws {
        #expect(try detect(Array("ok ".utf8) + [0xC3, 0x28]).encoding == .isoLatin1)
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func utf16WithoutByteOrderMark(encoding: TextEncoding) throws {
        #expect(try detect(accentedText, as: encoding.foundationEncoding) == encoding)
    }

    @Test func windowsLatin1Sample() throws {
        let text = "He said \u{201C}caf\u{E9}\u{201D} \u{2014} na\u{EF}ve.\n"
        #expect(try detect(text, as: .windowsCP1252) == .windowsLatin1)
    }

    @Test func isoLatin1Sample() throws {
        let text = "Gr\u{FC}\u{DF}e aus M\u{FC}nchen \u{A9}\n"
        #expect(try detect(text, as: .isoLatin1) == .isoLatin1)
    }

    @Test func macRomanSampleIsDetectedAsWindowsLatin1() throws {
        let text = "Cr\u{E8}me br\u{FB}l\u{E9}e \u{2022} \u{2122} \u{FB01} l\u{2019}\u{E9}t\u{E9}\n"
        #expect(try detect(text, as: .macOSRoman) == .windowsLatin1)
    }

    @Test func macRomanTableDecodesMacRomanBytesExactly() throws {
        let text = "Cr\u{E8}me br\u{FB}l\u{E9}e \u{2022} \u{2122} \u{FB01} \u{F8FF}\n"
        let bytes = try #require(text.data(using: .macOSRoman))
        let table = try #require(TextEncoding.macRoman.singleByteTable)
        let decoded = bytes.compactMap { table.scalar(for: $0) }
        #expect(String(String.UnicodeScalarView(decoded)) == text)
    }

    @Test func windowsLatin1TableLeavesFiveBytesUndefined() throws {
        let table = try #require(TextEncoding.windowsLatin1.singleByteTable)
        let undefined = (0...UInt8.max).filter { table.scalar(for: $0) == nil }
        #expect(undefined == [0x81, 0x8D, 0x8F, 0x90, 0x9D])
    }

    @Test func emptyFileIsUTF8() throws {
        #expect(try detect([]) == .init(encoding: .utf8, byteOrderMarkLength: 0))
    }

    @Test(arguments: [(0x41, TextEncoding.utf8), (0xE9, .isoLatin1)] as [(UInt8, TextEncoding)])
    func oneByteFile(byte: UInt8, encoding: TextEncoding) throws {
        #expect(try detect([byte]).encoding == encoding)
    }

    @Test func sequenceCutByTheReadLimitStaysUTF8() throws {
        let bytes = MemoryBytes(Data("ab\u{20AC}".utf8))
        #expect(try EncodingDetector.detect(bytes, limit: 3).encoding == .utf8)
    }

    @Test func readsNoMoreThanTheLimit() throws {
        let bytes = MemoryBytes(Data("abc".utf8) + Data([0xFF]))
        #expect(try EncodingDetector.detect(bytes, limit: 3).encoding == .utf8)
    }
}

/// D-b rule 3: mostly-valid UTF-8 is UTF-8 (review decision 15).
@Suite struct MostlyValidUTF8Tests {
    private let accentedText = "caf\u{E9} na\u{EF}ve r\u{E9}sum\u{E9}\n"
    /// A byte that is never part of valid UTF-8 (Unicode Table 3-7).
    private static let invalidByte: UInt8 = 0xFF

    private func detect(_ bytes: [UInt8]) throws -> TextEncoding {
        try EncodingDetector.detect(MemoryBytes(Data(bytes))).encoding
    }

    @Test func oneInvalidByteInUTF8TextIsUTF8() throws {
        var bytes = Array(accentedText.utf8)
        bytes.insert(Self.invalidByte, at: bytes.count / 2)
        #expect(try detect(bytes) == .utf8)
    }

    @Test func invalidBytesScatteredThroughUTF8TextIsUTF8() throws {
        let invalidByteCount = 3
        var bytes = Array(String(repeating: accentedText, count: invalidByteCount).utf8)
        let spacing = bytes.count / invalidByteCount
        for index in (0..<invalidByteCount).reversed() {
            bytes.insert(Self.invalidByte, at: index * spacing + 1)
        }
        #expect(try detect(bytes) == .utf8)
    }

    /// `«ESPAÑA»` and `«JOSÉ»` pair up into valid two-byte sequences in Latin-1, and the
    /// other accented letters don't. Foundation answers CP1252 for these bytes (rule 4).
    @Test func latin1WithAccentedLettersThatPairUpFallsThrough() throws {
        let text =
            "\u{AB}ESPA\u{D1}A\u{BB} y \u{AB}JOS\u{C9}\u{BB} en M\u{E1}laga: "
            + "se\u{F1}ora Pe\u{F1}a, \u{BF}qu\u{E9} tal?\n"
        let data = try #require(text.data(using: .isoLatin1))
        #expect(try detect(Array(data)) == .windowsLatin1)
    }

    @Test func asManyInvalidBytesAsMultiByteSequencesFallsThrough() throws {
        let bytes =
            Array("caf\u{E9} ".utf8) + [Self.invalidByte] + Array(" \u{FC}ber".utf8)
            + [Self.invalidByte]
        #expect(try detect(bytes) != .utf8)
    }

    /// The sample is valid ASCII; the invalid byte past it keeps rule 2 from applying.
    @Test func sampleWithoutMultiByteSequencesFallsThrough() throws {
        let ascii = [UInt8](repeating: UInt8(ascii: "a"), count: EncodingDetector.sampleByteCount)
        #expect(try detect(ascii + [Self.invalidByte]) != .utf8)
    }

    /// Characters whose UTF-16 bytes form valid UTF-8 pairs (`C3 80` little-endian,
    /// `C3 A9` big-endian), and an `é` whose bytes don't.
    @Test(arguments: [
        ("\u{80C3}", TextEncoding.utf16LittleEndian), ("\u{C3A9}", .utf16BigEndian),
    ])
    func utf16WithBytesThatPairUpIsUTF16(character: String, encoding: TextEncoding) throws {
        let text = "a\(character) b\(character) caf\u{E9}\n"
        let data = try #require(text.data(using: encoding.foundationEncoding))
        #expect(try detect(Array(data)) == encoding)
    }

    /// Two valid sequences and one invalid byte, then a `€` the sample's end cuts after
    /// two bytes: counting those as invalid would make three.
    @Test func sequenceCutByTheSampleIsNotInvalid() throws {
        let head = Array("\u{E9}\u{E9}".utf8) + [Self.invalidByte]
        let cutBytesInSample = 2
        let padding = [UInt8](
            repeating: UInt8(ascii: "a"),
            count: EncodingDetector.sampleByteCount - head.count - cutBytesInSample)
        #expect(try detect(head + padding + Array("\u{20AC} tail".utf8)) == .utf8)
    }

    @Test(arguments: 0..<200)
    func corruptedUTF8IsUTF8AndRoundTrips(seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed))
        let characters = Self.randomText(using: &rng)
        let nonASCIICount = characters.count(where: { !$0.isASCII })
        let corruptionCount = Int.random(in: 1...(nonASCIICount - 1) / 2, using: &rng)
        let corrupted = Set(characters.indices.shuffled(using: &rng).prefix(corruptionCount))
        var bytes: [UInt8] = []
        var invalidBytes: [UInt8] = []
        for (index, character) in characters.enumerated() {
            guard corrupted.contains(index) else {
                bytes += character.utf8
                continue
            }
            let byte = Self.neverValidBytes.randomElement(using: &rng) ?? Self.invalidByte
            invalidBytes.append(byte)
            bytes.append(byte)
        }
        #expect(try detect(bytes) == .utf8)
        let decoded = TextDecoder.decode(Data(bytes), as: .utf8)
        #expect(decoded.placeholders.count == invalidBytes.count)
        #expect(Self.bytes(of: decoded, placeholderBytes: invalidBytes) == bytes)
    }

    /// Bytes no valid UTF-8 sequence contains (Unicode Table 3-7).
    private static let neverValidBytes: [UInt8] = [0xC0, 0xC1] + Array(0xF5...0xFF)
    private static let asciiPool = Array("abcdefghij XYZ.,\n")
    /// Two-, three- and four-byte characters.
    private static let nonASCIIPool: [Character] = [
        "\u{E9}", "\u{DF}", "\u{20AC}", "\u{4E2D}", "\u{1F600}",
    ]
    private static let maximumCharacterCount = 4_000
    /// Three non-ASCII characters leave room for one corrupted byte with two sequences left.
    private static let minimumNonASCIICount = 3

    private static func randomText(using rng: inout SplitMix64) -> [Character] {
        while true {
            let count = Int.random(in: minimumNonASCIICount...maximumCharacterCount, using: &rng)
            let nonASCIIShare = Double.random(in: 0...1, using: &rng)
            let characters = (0..<count).map { _ in
                let pool =
                    Double.random(in: 0..<1, using: &rng) < nonASCIIShare
                    ? nonASCIIPool : asciiPool
                return pool.randomElement(using: &rng) ?? " "
            }
            if characters.count(where: { !$0.isASCII }) >= minimumNonASCIICount {
                return characters
            }
        }
    }

    /// The decoded text encoded back as UTF-8, each placeholder as its original byte.
    private static func bytes(of decoded: DecodedText, placeholderBytes: [UInt8]) -> [UInt8] {
        let units = Array(decoded.text.utf16)
        var bytes: [UInt8] = []
        var start = 0
        for (placeholder, byte) in zip(decoded.placeholders, placeholderBytes) {
            bytes += String(decoding: units[start..<placeholder.unitOffset], as: UTF16.self).utf8
            bytes.append(byte)
            start = placeholder.unitOffset + 1
        }
        return bytes + String(decoding: units[start...], as: UTF16.self).utf8
    }
}
