import Foundation
import Testing

@testable import TwinPanesCore

/// A source that claims `length` bytes and delivers only `data`.
private struct ShortBytes: ByteReading {
    let data: Data
    let length: UInt64

    func read(_ range: Range<UInt64>) throws -> Data {
        data.prefix(Int(range.upperBound)).dropFirst(Int(range.lowerBound))
    }
}

@Suite struct TextLineScannerTests {
    private static let utf16: [TextEncoding] = [.utf16LittleEndian, .utf16BigEndian]

    private func longest(
        _ data: Data, _ encoding: TextEncoding, markLength: Int = 0,
        chunkByteCount: Int = TextLineScanner.defaultChunkByteCount
    ) throws -> Int {
        try TextLineScanner.longestLineUnitCount(
            of: MemoryBytes(data),
            as: EncodingDetection(encoding: encoding, byteOrderMarkLength: markLength),
            chunkByteCount: chunkByteCount)
    }

    private func encoded(_ text: String, _ encoding: TextEncoding) throws -> Data {
        try #require(text.data(using: encoding.foundationEncoding))
    }

    /// Every chunk size up to the file's, so each CR LF and code unit meets a boundary.
    @Test(arguments: TextEncoding.allCases)
    func linesEndAtLFCRAndCRLFAcrossChunkBoundaries(encoding: TextEncoding) throws {
        let longestLine = "caf\u{E9} au lait"
        let data = try encoded("ab\r\n\(longestLine)\r\ncd\re\n\nfg\r", encoding)
        let expected =
            encoding == .utf8 ? longestLine.utf8.count : longestLine.utf16.count
        for chunkByteCount in 1...data.count {
            #expect(try longest(data, encoding, chunkByteCount: chunkByteCount) == expected)
        }
    }

    @Test(arguments: TextEncoding.allCases)
    func textWithoutLineEndingsIsOneLine(encoding: TextEncoding) throws {
        #expect(try longest(encoded("abcd", encoding), encoding) == 4)
    }

    @Test func emptyFileHasNoLine() throws {
        #expect(try longest(Data(), .utf8) == 0)
    }

    @Test(arguments: [TextEncoding.utf8] + utf16)
    func byteOrderMarkIsNotPartOfTheFirstLine(encoding: TextEncoding) throws {
        let mark = try encoded("\u{FEFF}", encoding)
        let data = try mark + encoded("abc\nd", encoding)
        #expect(try longest(data, encoding, markLength: mark.count) == 3)
        #expect(try longest(mark, encoding, markLength: mark.count) == 0)
    }

    /// Units with a 0x0A or 0x0D byte, and neighbors that spell one across a boundary.
    @Test(arguments: utf16)
    func utf16BytesThatLookLikeLineEndingsDoNotEndALine(encoding: TextEncoding) throws {
        let line = "\u{0A0A}\u{0D0D}\u{4E0A}\u{0A00}\u{0D00}\u{000B}\u{0A4E}"
        let data = try encoded("\(line)\na", encoding)
        #expect(try longest(data, encoding) == line.utf16.count)
    }

    @Test(arguments: utf16)
    func utf16SurrogatePairIsTwoUnits(encoding: TextEncoding) throws {
        #expect(try longest(encoded("\u{1F600}a\n", encoding), encoding) == 3)
    }

    @Test(arguments: utf16)
    func oddLastByteInUTF16CountsAsAUnit(encoding: TextEncoding) throws {
        let data = try encoded("a\nbc", encoding) + Data([0x41])
        #expect(try longest(data, encoding) == 3)
    }

    @Test(arguments: TextEncoding.allCases, 0..<20)
    func matchesSplittingTheText(encoding: TextEncoding, seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed))
        let pool = ["a", "b", " ", "\u{E9}", "\n", "\r", "\r\n"]
        let count = Int.random(in: 0...200, using: &rng)
        let text = (0..<count).map { _ in pool.randomElement(using: &rng) ?? "" }.joined()
        let lines = text.unicodeScalars.split { $0 == "\n" || $0 == "\r" }.map { String($0) }
        let lengths = lines.map { encoding == .utf8 ? $0.utf8.count : $0.utf16.count }
        let chunkByteCount = Int.random(in: 1...64, using: &rng)
        let measured = try longest(
            encoded(text, encoding), encoding, chunkByteCount: chunkByteCount)
        #expect(measured == lengths.max() ?? 0)
    }

    @Test func sourceShorterThanItsLengthThrows() {
        let source = ShortBytes(data: Data("abc".utf8), length: 5)
        #expect(throws: ByteSourceError.truncated(expected: 5, available: 3)) {
            try TextLineScanner.longestLineUnitCount(
                of: source, as: EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
        }
    }
}
