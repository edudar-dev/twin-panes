import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct VisualRowsTests {
    private static let segment = 8

    /// The row starts after 0, as the walker finds them in `bytes`.
    private static func rowStarts(
        _ bytes: [UInt8], as encoding: TextEncoding = .utf8, reachesEnd: Bool = true
    ) -> [Int] {
        bytes.withUnsafeBytes { raw in
            var walker = VisualRowWalker(
                raw, rule: VisualRowRule(encoding, segmentByteCount: segment),
                reachesEnd: reachesEnd)
            var starts: [Int] = []
            while let rowBreak = walker.next() { starts.append(rowBreak.nextRowStart) }
            return starts
        }
    }

    private static func rowStarts(_ text: String, reachesEnd: Bool = true) -> [Int] {
        rowStarts(Array(text.utf8), reachesEnd: reachesEnd)
    }

    @Test func rowsStartAfterEachLineEnding() {
        #expect(Self.rowStarts("a\nb\r\nc\rd") == [2, 5, 7])
        #expect(Self.rowStarts("a\n") == [2])
        #expect(Self.rowStarts("a\r") == [2])
    }

    @Test func aLineFillingTheSegmentDoesNotLeaveAnEmptyRow() {
        #expect(Self.rowStarts("12345678\nx") == [9])
        #expect(Self.rowStarts("12345678\r\nx") == [10])
        #expect(Self.rowStarts("12345678") == [])
    }

    @Test func aLongerLineContinuesOnFurtherRows() {
        #expect(Self.rowStarts("123456789\nx") == [8, 10])
        #expect(Self.rowStarts(String(repeating: "a", count: 20)) == [8, 16])
    }

    @Test(arguments: ["é", "€", "😀"])
    func aUTF8SequenceIsNotCut(character: String) {
        // Starts one byte before the segment ends.
        let text = "1234567" + character + "x"
        #expect(Self.rowStarts(text) == [7])
    }

    @Test func continuationBytesWithoutALeadAreCutAtTheSegment() {
        #expect(Self.rowStarts([UInt8](repeating: 0x80, count: 10)) == [8])
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func aUTF16SurrogatePairIsNotCut(encoding: TextEncoding) throws {
        let bytes = try #require("abc😀d".data(using: encoding.foundationEncoding))
        #expect(Self.rowStarts([UInt8](bytes), as: encoding) == [6])
    }

    @Test func utf16IgnoresLineEndingBytesThatCrossUnits() {
        // U+0A00 U+000A U+000D in little endian: the 0A of the first unit isn't a LF.
        let bytes: [UInt8] = [0x00, 0x0A, 0x0A, 0x00, 0x0D, 0x00]
        #expect(Self.rowStarts(bytes, as: .utf16LittleEndian) == [4, 6])
    }

    @Test func aTrailingCarriageReturnWaitsForTheNextByte() {
        #expect(Self.rowStarts("ab\r", reachesEnd: false) == [])
    }

    @Test func aFullSegmentWaitsToSeeWhatFollows() {
        #expect(Self.rowStarts("12345678", reachesEnd: false) == [])
        #expect(Self.rowStarts("123456789", reachesEnd: false) == [8])
    }
}
