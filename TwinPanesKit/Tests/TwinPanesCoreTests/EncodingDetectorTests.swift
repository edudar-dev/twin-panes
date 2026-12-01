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
