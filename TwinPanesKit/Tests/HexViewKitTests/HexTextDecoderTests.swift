import Foundation
import Testing

@testable import HexViewKit

@Suite struct HexTextDecoderTests {
    @Test func ebcdicCP037DecodesAndEncodesStandardCharacters() throws {
        // "Hello 09" in EBCDIC CP037: H=C8 e=85 l=93 o=96 ' '=40 0=F0 9=F9
        let bytes = Data([0xC8, 0x85, 0x93, 0x93, 0x96, 0x40, 0xF0, 0xF9])
        #expect(HexTextDecoder.decodeText(bytes, encoding: .ebcdicCP037) == "Hello 09")
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.character(for: 0xC1) == "A")
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.character(for: 0xBA) == "[")
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.character(for: 0xBB) == "]")
        // Control bytes (NUL=0x00, LF=0x25, NEL=0x15) decode as non-printable dot.
        let controls = Data([0x00, 0x25, 0x15, 0xC1])
        #expect(HexTextDecoder.decodeText(controls, encoding: .ebcdicCP037) == "...A")
        // Encoding back produces the original EBCDIC bytes and rejects unencodable chars.
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.encodedBytes(for: "A") == Data([0xC1]))
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.encodedBytes(for: " ") == Data([0x40]))
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.encodedBytes(for: "€") == nil)
        #expect(HexViewOptions.TextEncoding.ebcdicCP037.encodedBytes(for: "\n") == nil)
        // Full 256-byte table is bijective over U+0000...U+00FF.
        var seen = Set<UInt32>()
        for byte in UInt8.min...UInt8.max {
            let scalar = HexTextDecoder.ebcdicCP037Scalar(for: byte)
            seen.insert(scalar.value)
            #expect(HexTextDecoder.ebcdicCP037Byte(for: scalar) == byte)
        }
        #expect(seen.count == 256)
    }

    @Test func utf8DecodesMultiByteAndInvalidSequences() {
        // "A" (1B) + "é" (2B: C3 A9) + "€" (3B: E2 82 AC) + "😀" (4B: F0 9F 98 80) + invalid 0xFF
        let bytes = Data([
            0x41, 0xC3, 0xA9, 0xE2, 0x82, 0xAC, 0xF0, 0x9F, 0x98, 0x80, 0xFF,
        ])
        let cells = HexTextDecoder.decodeRow(
            bytes: bytes, windowStart: 0, rowRange: 0..<UInt64(bytes.count), encoding: .utf8)
        #expect(cells.count == bytes.count)
        #expect(cells[0] == .init(kind: .scalar("A"), byteRange: 0..<1))
        #expect(cells[1] == .init(kind: .scalar("é"), byteRange: 1..<3))
        #expect(cells[2] == .init(kind: .continuation, byteRange: 1..<3))
        #expect(cells[3] == .init(kind: .scalar("€"), byteRange: 3..<6))
        #expect(cells[4] == .init(kind: .continuation, byteRange: 3..<6))
        #expect(cells[5] == .init(kind: .continuation, byteRange: 3..<6))
        #expect(cells[6] == .init(kind: .scalar("😀"), byteRange: 6..<10))
        #expect(cells[7] == .init(kind: .continuation, byteRange: 6..<10))
        #expect(cells[8] == .init(kind: .continuation, byteRange: 6..<10))
        #expect(cells[9] == .init(kind: .continuation, byteRange: 6..<10))
        #expect(cells[10] == .init(kind: .invalid, byteRange: 10..<11))
        #expect(HexTextDecoder.decodeText(bytes, encoding: .utf8) == "Aé€😀\u{FFFD}")
    }

    @Test func utf8HandlesRowAndPageBoundariesWithContext() {
        // Place "€" (E2 82 AC) across a 64 KiB page boundary at offsets 65534..65537.
        let pageBoundary: UInt64 = 65_536
        let windowStart = pageBoundary - 3
        let window = Data([0x41, 0xE2, 0x82, 0xAC, 0x42])  // 65533..65538
        let beforeCells = HexTextDecoder.decodeRow(
            bytes: window, windowStart: windowStart,
            rowRange: windowStart..<pageBoundary, encoding: .utf8)
        #expect(beforeCells[0] == .init(kind: .scalar("A"), byteRange: 65_533..<65_534))
        #expect(beforeCells[1] == .init(kind: .scalar("€"), byteRange: 65_534..<65_537))
        #expect(beforeCells[2] == .init(kind: .continuation, byteRange: 65_534..<65_537))

        let afterCells = HexTextDecoder.decodeRow(
            bytes: window, windowStart: windowStart,
            rowRange: pageBoundary..<(pageBoundary + 2), encoding: .utf8)
        #expect(afterCells[0] == .init(kind: .continuation, byteRange: 65_534..<65_537))
        #expect(afterCells[1] == .init(kind: .scalar("B"), byteRange: 65_537..<65_538))
        #expect(
            HexTextDecoder.characterRange(
                containing: pageBoundary, in: window, windowStart: windowStart, encoding: .utf8)
                == 65_534..<65_537)
    }

    @Test func utf8RejectsTruncatedOverlongAndSurrogateSequences() {
        // Overlong 'A' (C1 81), UTF-16 surrogate U+D800 (ED A0 80), truncated "€" (E2 82) at EOF
        let bytes = Data([0xC1, 0x81, 0xED, 0xA0, 0x80, 0xE2, 0x82])
        let cells = HexTextDecoder.decodeRow(
            bytes: bytes, windowStart: 0, rowRange: 0..<UInt64(bytes.count), encoding: .utf8)
        #expect(cells.allSatisfy { $0.kind == .invalid })
        #expect(
            HexTextDecoder.decodeText(bytes, encoding: .utf8)
                == String(repeating: "\u{FFFD}", count: bytes.count))
    }

    @Test func utf16LEAndBEDecodeAlignmentSurrogatesAndTruncatedOddTail() {
        // UTF-16 LE: "A" (41 00) + "😀" (3D D8 00 DE) + control LF (0A 00) + trailing odd byte (42)
        let le = Data([0x41, 0x00, 0x3D, 0xD8, 0x00, 0xDE, 0x0A, 0x00, 0x42])
        let leCells = HexTextDecoder.decodeRow(
            bytes: le, windowStart: 0, rowRange: 0..<UInt64(le.count),
            encoding: .utf16LittleEndian)
        #expect(leCells[0] == .init(kind: .scalar("A"), byteRange: 0..<2))
        #expect(leCells[1] == .init(kind: .continuation, byteRange: 0..<2))
        #expect(leCells[2] == .init(kind: .scalar("😀"), byteRange: 2..<6))
        #expect(leCells[3] == .init(kind: .continuation, byteRange: 2..<6))
        #expect(leCells[4] == .init(kind: .continuation, byteRange: 2..<6))
        #expect(leCells[5] == .init(kind: .continuation, byteRange: 2..<6))
        #expect(leCells[6] == .init(kind: .nonPrintable, byteRange: 6..<8))
        #expect(leCells[7] == .init(kind: .continuation, byteRange: 6..<8))
        #expect(leCells[8] == .init(kind: .invalid, byteRange: 8..<9))
        #expect(HexTextDecoder.decodeText(le, encoding: .utf16LittleEndian) == "A😀.\u{FFFD}")

        // UTF-16 BE: "A" (00 41) + unpaired high surrogate (D8 3D) + "B" (00 42)
        let be = Data([0x00, 0x41, 0xD8, 0x3D, 0x00, 0x42])
        let beCells = HexTextDecoder.decodeRow(
            bytes: be, windowStart: 0, rowRange: 0..<UInt64(be.count), encoding: .utf16BigEndian)
        #expect(beCells[0] == .init(kind: .scalar("A"), byteRange: 0..<2))
        #expect(beCells[2] == .init(kind: .invalid, byteRange: 2..<4))
        #expect(beCells[3] == .init(kind: .continuation, byteRange: 2..<4))
        #expect(beCells[4] == .init(kind: .scalar("B"), byteRange: 4..<6))
        #expect(HexTextDecoder.decodeText(be, encoding: .utf16BigEndian) == "A\u{FFFD}B")
    }

    @Test func utf16SurrogatePairAcrossPageBoundary() {
        // Place UTF-16 BE "😀" (D8 3D DE 00) across a 64 KiB boundary at 65534..65538.
        let pageBoundary: UInt64 = 65_536
        let windowStart = pageBoundary - 2
        let window = Data([0xD8, 0x3D, 0xDE, 0x00, 0x00, 0x41])  // 65534..65540
        let before = HexTextDecoder.decodeRow(
            bytes: window, windowStart: windowStart,
            rowRange: windowStart..<pageBoundary, encoding: .utf16BigEndian)
        #expect(before[0] == .init(kind: .scalar("😀"), byteRange: 65_534..<65_538))
        #expect(before[1] == .init(kind: .continuation, byteRange: 65_534..<65_538))

        let after = HexTextDecoder.decodeRow(
            bytes: window, windowStart: windowStart,
            rowRange: pageBoundary..<(pageBoundary + 4), encoding: .utf16BigEndian)
        #expect(after[0] == .init(kind: .continuation, byteRange: 65_534..<65_538))
        #expect(after[1] == .init(kind: .continuation, byteRange: 65_534..<65_538))
        #expect(after[2] == .init(kind: .scalar("A"), byteRange: 65_538..<65_540))
        #expect(after[3] == .init(kind: .continuation, byteRange: 65_538..<65_540))
    }

    @Test func hexCopyFormatsAllEncodings() {
        #expect(HexCopy.string(Data([0xC8, 0x89]), as: .text(.ebcdicCP037)) == "Hi")
        #expect(HexCopy.string(Data("€".utf8), as: .text(.utf8)) == "€")
        #expect(
            HexCopy.string(Data([0x41, 0x00, 0xAC, 0x20]), as: .text(.utf16LittleEndian)) == "A€")
        #expect(HexCopy.string(Data([0x00, 0x41, 0x20, 0xAC]), as: .text(.utf16BigEndian)) == "A€")
    }

    @Test func utf16OddWindowStartDoesNotUnderflowAndDecodeTextCrossesChunkBoundary() {
        // Odd windowStart == rowRange.lowerBound must treat the truncated leading byte as invalid.
        let leOdd = HexTextDecoder.decodeRow(
            bytes: Data([0x00, 0x41, 0x00]), windowStart: 1, rowRange: 1..<4,
            encoding: .utf16LittleEndian)
        #expect(leOdd.count == 3)
        #expect(leOdd[0] == .init(kind: .invalid, byteRange: 1..<2))
        #expect(leOdd[1] == .init(kind: .scalar("A"), byteRange: 2..<4))
        #expect(leOdd[2] == .init(kind: .continuation, byteRange: 2..<4))
        #expect(
            HexTextDecoder.characterRange(
                containing: 1, in: Data([0x00]), windowStart: 1, encoding: .utf16BigEndian)
                == 1..<2)

        // Multi-byte UTF-8 and UTF-16 surrogate pair straddling the 16 KiB decodeText chunk boundary.
        let chunk = 16 * 1024
        var utf8Buf = Data(repeating: 0x41, count: chunk - 1)
        utf8Buf.append(contentsOf: [0xE2, 0x82, 0xAC, 0x42])  // '€' spans chunk-1..chunk+2
        let decodedUTF8 = HexTextDecoder.decodeText(utf8Buf, encoding: .utf8)
        #expect(decodedUTF8.count == chunk + 1)
        #expect(decodedUTF8.hasSuffix("A€B"))

        var utf16Buf = Data(repeating: 0x00, count: chunk - 2)
        for i in stride(from: 0, to: chunk - 2, by: 2) { utf16Buf[i] = 0x41 }  // 'A'
        utf16Buf.append(contentsOf: [0x3D, 0xD8, 0x00, 0xDE])  // LE '😀' spans chunk-2..chunk+2
        let decodedUTF16 = HexTextDecoder.decodeText(utf16Buf, encoding: .utf16LittleEndian)
        #expect(decodedUTF16.hasSuffix("A😀"))
    }
}
