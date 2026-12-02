import Foundation
import Testing

@testable import TwinPanesCore

extension TextTreeDiffTests {
    @Test func appendingStartsAtTheEnd() throws {
        let result = try change(Self.lines) { try $0.replace(16..<16, with: Data("eee".utf8)) }
        #expect(result == window(16..<16, 16..<19))
    }

    @Test func deletingWholeLinesWidensToNothingMore() throws {
        #expect(
            try change(Self.lines) { try $0.replace(4..<8, with: Data()) } == window(4..<8, 4..<4))
    }

    @Test func editInALongLineWidensToTheLineAcrossReads() throws {
        let longLine = [UInt8](repeating: UInt8(ascii: "x"), count: 10_000)
        let bytes = Array("a\n".utf8) + longLine + Array("\nb\n".utf8)
        let result = try change(bytes) { try $0.replace(5_000..<5_001, with: Data("yy".utf8)) }
        #expect(result == window(2..<10_003, 2..<10_004))
    }

    @Test func aLineLongerThanTheLimitAsksToDecodeAgain() throws {
        let bytes = Array("a\n".utf8) + [UInt8](repeating: UInt8(ascii: "x"), count: 100) + [0x0A]
        #expect(
            try change(bytes, limit: 50) { try $0.replace(50..<51, with: Data("y".utf8)) }
                == .decodeAgain)
    }

    @Test func aReplacementOverMostOfTheFileAsksToDecodeAgain() throws {
        #expect(
            try change(Self.lines, limit: 8) { try $0.replace(2..<14, with: Data("q".utf8)) }
                == .decodeAgain)
    }

    @Test func multiByteCharactersStayInTheirLine() throws {
        let bytes = Array("é\nxé\nz".utf8)
        #expect(
            try change(bytes) { try $0.replace(3..<4, with: Data("y".utf8)) }
                == window(3..<7, 3..<7))
    }

    @Test func aCarriageReturnLineFeedPairIsNeverSplit() throws {
        let bytes = Array("a\r\nb\r\n".utf8)
        let result = try change(bytes) { try $0.replace(2..<2, with: Data("X".utf8)) }
        #expect(result == window(0..<3, 0..<4))
    }

    @Test func aLoneCarriageReturnEndsALine() throws {
        let bytes = Array("a\rb\rc".utf8)
        #expect(
            try change(bytes) { try $0.replace(2..<3, with: Data("X".utf8)) }
                == window(2..<4, 2..<4))
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func utf16WindowsAlignToCodeUnitsAfterTheByteOrderMark(encoding: TextEncoding) throws {
        let isBigEndian = encoding == .utf16BigEndian
        func units(_ text: String) -> [UInt8] {
            text.utf16.flatMap {
                isBigEndian
                    ? [UInt8($0 >> 8), UInt8($0 & 0xFF)] : [UInt8($0 & 0xFF), UInt8($0 >> 8)]
            }
        }
        let bytes = (isBigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]) + units("a\nb\nc\n")
        let replaced = try change(bytes, encoding: encoding, bom: 2) {
            try $0.replace(6..<8, with: Data(units("X")))
        }
        #expect(replaced == window(6..<10, 6..<10))
        let shifted = try change(bytes, encoding: encoding, bom: 2) {
            try $0.replace(7..<7, with: Data([0x41]))
        }
        #expect(shifted == window(6..<14, 6..<15))
    }

    @Test func touchingTheByteOrderMarkAsksToDecodeAgain() throws {
        let bytes = [0xEF, 0xBB, 0xBF] + Self.lines
        #expect(
            try change(bytes, bom: 3) { try $0.replace(1..<2, with: Data([0x41])) } == .decodeAgain)
    }

    @Test func undoingBackToAnEarlierVersionIsTheMirrorOfTheEdit() throws {
        let buffer = try fixture.buffer(Self.lines)
        let diff = TextTreeDiff(encoding: .utf8, byteOrderMarkLength: 0)
        let before = buffer.snapshot()
        try buffer.replace(5..<6, with: Data("XY".utf8))
        let edited = buffer.snapshot()
        buffer.restore(before.tree)
        #expect(try diff.change(from: edited, to: buffer.snapshot()) == window(4..<9, 4..<8))
        #expect(try diff.change(from: before, to: buffer.snapshot()) == .none)
    }
}
