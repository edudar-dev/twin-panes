import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct TextDecoderTests {
    /// Bytes and their text, `?` marking each placeholder of `placeholderByteCount` bytes.
    struct InvalidCase: CustomTestStringConvertible, Sendable {
        let name: String
        let bytes: [UInt8]
        let text: String
        var placeholderByteCount = 1
        var testDescription: String { name }
    }

    private static let utf8Cases: [InvalidCase] = [
        .init(name: "lone continuation", bytes: [0x61, 0x80], text: "a?"),
        .init(name: "never valid", bytes: [0xFF, 0xF5, 0xC1], text: "???"),
        .init(name: "cut short", bytes: [0xE2, 0x82, 0x61], text: "??a"),
        .init(name: "cut by the end", bytes: [0x61, 0xF0, 0x9F, 0x98], text: "a???"),
        .init(name: "overlong", bytes: [0xC0, 0xAF, 0xE0, 0x80, 0xAF], text: "?????"),
        .init(name: "surrogate", bytes: [0xED, 0xA0, 0x80], text: "???"),
        .init(name: "above U+10FFFF", bytes: [0xF4, 0x90, 0x80, 0x80], text: "????"),
    ]

    /// Big-endian bytes; the little-endian test swaps each pair.
    private static let utf16Cases: [InvalidCase] = [
        .init(
            name: "lone high", bytes: [0xD8, 0x3D, 0, 0x61], text: "?a", placeholderByteCount: 2),
        .init(
            name: "high last", bytes: [0, 0x61, 0xD8, 0x3D], text: "a?", placeholderByteCount: 2),
        .init(name: "lone low", bytes: [0xDE, 0, 0, 0x61], text: "?a", placeholderByteCount: 2),
        .init(name: "odd trailing byte", bytes: [0, 0x61, 0x62], text: "a?"),
    ]

    private func expect(_ decoded: DecodedText, matches invalid: InvalidCase) {
        let expectedText = invalid.text.replacingOccurrences(of: "?", with: "\u{FFFD}")
        let placeholders = invalid.text.utf8.enumerated().filter { $0.element == UInt8(ascii: "?") }
            .map { TextPlaceholder(unitOffset: $0.offset, byteCount: invalid.placeholderByteCount) }
        #expect(decoded == DecodedText(text: expectedText, placeholders: placeholders))
    }

    @Test(arguments: utf8Cases)
    func invalidUTF8BecomesOnePlaceholderPerByte(invalid: InvalidCase) {
        expect(TextDecoder.decode(Data(invalid.bytes), as: .utf8), matches: invalid)
    }

    @Test(arguments: utf16Cases)
    func invalidUTF16BigEndian(invalid: InvalidCase) {
        expect(TextDecoder.decode(Data(invalid.bytes), as: .utf16BigEndian), matches: invalid)
    }

    @Test(arguments: utf16Cases)
    func invalidUTF16LittleEndian(invalid: InvalidCase) {
        var bytes = invalid.bytes
        for pair in stride(from: 0, to: bytes.count - 1, by: 2) { bytes.swapAt(pair, pair + 1) }
        expect(TextDecoder.decode(Data(bytes), as: .utf16LittleEndian), matches: invalid)
    }

    @Test(arguments: [0x81, 0x8D, 0x8F, 0x90, 0x9D] as [UInt8])
    func undefinedWindowsLatin1ByteIsAPlaceholder(byte: UInt8) {
        let invalid = InvalidCase(name: "undefined", bytes: [0x61, byte, 0x62], text: "a?b")
        expect(TextDecoder.decode(Data(invalid.bytes), as: .windowsLatin1), matches: invalid)
    }

    @Test func placeholderOffsetsCountSurrogatePairsAsTwoUnits() {
        let decoded = TextDecoder.decode(Data("\u{1F600}".utf8) + Data([0xFF]), as: .utf8)
        #expect(decoded.placeholders == [TextPlaceholder(unitOffset: 2, byteCount: 1)])
    }

    @Test(arguments: TextEncoding.allCases)
    func emptyBytesDecodeToEmptyText(encoding: TextEncoding) {
        #expect(TextDecoder.decode(Data(), as: encoding) == DecodedText(text: "", placeholders: []))
    }
}

@Suite struct TextRoundTripTests {
    private static let unicodeText = "a\u{E9}\u{20AC}\u{4E2D}\u{1F600}\r\n\u{0}z"

    @Test(arguments: [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian])
    func unicodeTextSurvivesEncodeThenDecode(encoding: TextEncoding) throws {
        let bytes = try TextEncoder.encode(Self.unicodeText, as: encoding)
        #expect(bytes == Self.unicodeText.data(using: encoding.foundationEncoding))
        let decoded = TextDecoder.decode(bytes, as: encoding)
        #expect(decoded == DecodedText(text: Self.unicodeText, placeholders: []))
    }

    @Test(arguments: [TextEncoding.windowsLatin1, .isoLatin1, .macRoman])
    func everyDefinedByteSurvivesDecodeThenEncode(encoding: TextEncoding) throws {
        let table = try #require(encoding.singleByteTable)
        let bytes = Data((0...UInt8.max).filter { table.scalar(for: $0) != nil })
        let decoded = TextDecoder.decode(bytes, as: encoding)
        #expect(decoded.placeholders.isEmpty)
        #expect(try TextEncoder.encode(decoded.text, as: encoding) == bytes)
    }

    @Test func encoderNamesTheFirstCharacterTheEncodingCantHold() {
        #expect(throws: UnencodableCharacter(character: "\u{20AC}", encoding: .isoLatin1)) {
            try TextEncoder.encode("caf\u{E9} \u{20AC}5 \u{1F600}", as: .isoLatin1)
        }
    }

    @Test func encoderNamesTheWholeCharacterHoldingAnUnencodableScalar() {
        let decomposed: Character = "e\u{301}"
        #expect(throws: UnencodableCharacter(character: decomposed, encoding: .windowsLatin1)) {
            try TextEncoder.encode("x\(decomposed)", as: .windowsLatin1)
        }
    }
}
