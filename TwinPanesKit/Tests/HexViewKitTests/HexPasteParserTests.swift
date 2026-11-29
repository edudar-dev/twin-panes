import Foundation
import Testing

@testable import HexViewKit

@Suite struct HexPasteParserTests {
    @Test(arguments: [
        "4F 2a 9C", "4F2a9C", "0x4F, 0X2a, 0x9C,", "\t4F\n2a\r9C ", "4F\u{2003}2a,9C",
    ])
    func hexPairsAcceptSeparatorsAndPrefixes(_ input: String) throws {
        #expect(try HexPasteParser.parse(input, as: .hex) == Data([0x4F, 0x2A, 0x9C]))
    }

    @Test(arguments: [
        "A", "ABC", "0x", "0xA", "0x0xAA", "A B", "A,B", "0 xAA", "GG", "１２", "{0xAA}", "-01",
    ])
    func malformedHexRefusesTheWholePaste(_ input: String) {
        #expect(throws: HexPasteParser.Failure.invalidHex) {
            try HexPasteParser.parse(input, as: .hex)
        }
    }

    @Test(arguments: ["", " \t\n", ", ,"])
    func hexNeedsAtLeastOnePair(_ input: String) {
        #expect(throws: HexPasteParser.Failure.empty) {
            try HexPasteParser.parse(input, as: .hex)
        }
    }

    @Test func textUsesTheColumnEncoding() throws {
        #expect(try HexPasteParser.parse("Hello ~", as: .text(.ascii)) == Data("Hello ~".utf8))
        #expect(try HexPasteParser.parse("éÿ", as: .text(.latin1)) == Data([0xE9, 0xFF]))
        #expect(throws: HexPasteParser.Failure.unencodable("é")) {
            try HexPasteParser.parse("oké", as: .text(.ascii))
        }
        #expect(throws: HexPasteParser.Failure.unencodable("🙂")) {
            try HexPasteParser.parse("ok🙂", as: .text(.latin1))
        }
    }

    @Test(arguments: ["\n", "\u{00}", "\u{7F}", "\u{85}", "e\u{301}"])
    func textRejectsTheSameCharactersAsTyping(_ input: String) throws {
        let character = try #require(input.first)
        #expect(throws: HexPasteParser.Failure.unencodable(character)) {
            try HexPasteParser.parse(input, as: .text(.latin1))
        }
    }

    @Test func emptyTextIsRefused() {
        #expect(throws: HexPasteParser.Failure.empty) {
            try HexPasteParser.parse("", as: .text(.ascii))
        }
    }

    @Test func byteLimitCountsDecodedHexBytes() throws {
        let atLimit = String(repeating: "AA", count: HexCopy.maxBytes)
        let parsed = try HexPasteParser.parse(atLimit, as: .hex)
        #expect(parsed.count == HexCopy.maxBytes)
        #expect(parsed.first == 0xAA && parsed.last == 0xAA)
        #expect(throws: HexPasteParser.Failure.tooLarge) {
            try HexPasteParser.parse(atLimit + "AA", as: .hex)
        }
    }

    @Test func byteLimitCountsLatin1BytesInsteadOfUTF8() throws {
        let atLimit = String(repeating: "é", count: HexCopy.maxBytes)
        let parsed = try HexPasteParser.parse(atLimit, as: .text(.latin1))
        #expect(parsed.count == HexCopy.maxBytes)
        #expect(parsed.first == 0xE9 && parsed.last == 0xE9)
        #expect(throws: HexPasteParser.Failure.tooLarge) {
            try HexPasteParser.parse(atLimit + "é", as: .text(.latin1))
        }
    }
}
