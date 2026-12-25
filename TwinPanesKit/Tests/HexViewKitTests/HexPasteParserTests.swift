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
        #expect(try HexPasteParser.parse("A€😀", as: .text(.utf8)) == Data("A€😀".utf8))
        #expect(
            try HexPasteParser.parse("A€", as: .text(.utf16LittleEndian))
                == Data([0x41, 0x00, 0xAC, 0x20]))
        #expect(
            try HexPasteParser.parse("A€", as: .text(.utf16BigEndian))
                == Data([0x00, 0x41, 0x20, 0xAC]))
        #expect(try HexPasteParser.parse("Hi", as: .text(.ebcdicCP037)) == Data([0xC8, 0x89]))
        #expect(throws: HexPasteParser.Failure.unencodable("é")) {
            try HexPasteParser.parse("oké", as: .text(.ascii))
        }
        #expect(throws: HexPasteParser.Failure.unencodable("🙂")) {
            try HexPasteParser.parse("ok🙂", as: .text(.latin1))
        }
        #expect(throws: HexPasteParser.Failure.unencodable("€")) {
            try HexPasteParser.parse("ok€", as: .text(.ebcdicCP037))
        }
        #expect(throws: HexPasteParser.Failure.unencodable("\n")) {
            try HexPasteParser.parse("ok\n", as: .text(.utf8))
        }
        #expect(throws: HexPasteParser.Failure.unencodable("\n")) {
            try HexPasteParser.parse("ok\n", as: .text(.utf16LittleEndian))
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

    @Test func streamParseMatchesParseForHexAndTextAcrossSmallChunks() throws {
        for input in ["4F 2a 9C", "0x4F, 0X2a, 0x9C,", "4F\u{2003}2a,9C"] {
            var chunks: [Data] = []
            let count = try HexPasteParser.streamParse(
                Data(input.utf8), as: .hex, chunkSize: 2
            ) { chunks.append($0) }
            #expect(count == 3)
            #expect(chunks.map(\.count) == [2, 1])
            #expect(Data(chunks.joined()) == Data([0x4F, 0x2A, 0x9C]))
        }

        var latinChunks: [Data] = []
        let latinCount = try HexPasteParser.streamParse(
            Data("Hello éÿ!".utf8), as: .text(.latin1), chunkSize: 3
        ) { latinChunks.append($0) }
        #expect(latinCount == 9)
        #expect(
            Data(latinChunks.joined())
                == Data([0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x20, 0xE9, 0xFF, 0x21]))
    }

    @Test func streamParseAllowsInputsAbove16MiB() throws {
        let totalBytes = HexCopy.maxBytes + 64
        let input = Data(repeating: 0x41, count: totalBytes)  // ASCII 'A'
        var chunkCount = 0
        var received: UInt64 = 0
        let parsed = try HexPasteParser.streamParse(
            input, as: .text(.ascii), chunkSize: 4 * 1024 * 1024
        ) { chunk in
            chunkCount += 1
            received += UInt64(chunk.count)
        }
        #expect(parsed == UInt64(totalBytes))
        #expect(received == UInt64(totalBytes))
        #expect(chunkCount == 5)
    }

    @Test func streamParseEnforcesErrorsOverwriteCapAndCancellation() throws {
        #expect(throws: HexPasteParser.Failure.invalidHex) {
            try HexPasteParser.streamParse(Data("4F 2".utf8), as: .hex, chunkSize: 1) { _ in }
        }
        #expect(throws: HexPasteParser.Failure.unencodable("é")) {
            try HexPasteParser.streamParse(Data("oké".utf8), as: .text(.ascii), chunkSize: 2) { _ in
            }
        }
        #expect(throws: HexPasteParser.Failure.unencodable("🙂")) {
            try HexPasteParser.streamParse(Data("ok🙂".utf8), as: .text(.latin1), chunkSize: 2) {
                _ in
            }
        }
        let combining = try #require("e\u{301}".first)
        #expect(throws: HexPasteParser.Failure.unencodable(combining)) {
            try HexPasteParser.streamParse(Data("e\u{301}".utf8), as: .text(.latin1), chunkSize: 2)
            { _ in }
        }
        #expect(throws: HexPasteParser.Failure.runsPastEnd) {
            try HexPasteParser.streamParse(
                Data("4F 2A 9C".utf8), as: .hex, maxBytes: 2, chunkSize: 1
            ) { _ in }
        }
        var chunksBeforeCancel = 0
        #expect(throws: CancellationError.self) {
            try HexPasteParser.streamParse(
                Data(repeating: 0x41, count: 10), as: .text(.ascii), chunkSize: 3,
                isCancelled: { chunksBeforeCancel >= 1 }
            ) { _ in chunksBeforeCancel += 1 }
        }
        #expect(chunksBeforeCancel == 1)
    }

    @Test func streamParseSupportsUTF8UTF16AndEBCDIC() throws {
        var utf8Out = Data()
        let utf8Count = try HexPasteParser.streamParse(
            Data("A€😀".utf8), as: .text(.utf8), chunkSize: 3
        ) { utf8Out.append($0) }
        #expect(utf8Count == 8)
        #expect(utf8Out == Data("A€😀".utf8))

        var leOut = Data()
        let leCount = try HexPasteParser.streamParse(
            Data("A€".utf8), as: .text(.utf16LittleEndian), chunkSize: 2
        ) { leOut.append($0) }
        #expect(leCount == 4)
        #expect(leOut == Data([0x41, 0x00, 0xAC, 0x20]))

        var ebcdicOut = Data()
        let ebcdicCount = try HexPasteParser.streamParse(
            Data("Hi".utf8), as: .text(.ebcdicCP037), chunkSize: 1
        ) { ebcdicOut.append($0) }
        #expect(ebcdicCount == 2)
        #expect(ebcdicOut == Data([0xC8, 0x89]))

        #expect(throws: HexPasteParser.Failure.runsPastEnd) {
            try HexPasteParser.streamParse(
                Data("AB".utf8), as: .text(.utf16BigEndian), maxBytes: 3, chunkSize: 2
            ) { _ in }
        }
    }
}
