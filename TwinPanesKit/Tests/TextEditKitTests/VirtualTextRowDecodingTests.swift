import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

@Suite struct VirtualTextRowDecodingTests {
    /// Where the rows below start in their file.
    private static let start: UInt64 = 100

    private func row(_ bytes: [UInt8], as encoding: TextEncoding = .utf8) -> VirtualTextRow {
        VirtualTextRow(
            decoding: Data(bytes), from: Self.start, as: encoding, label: .line(1))
    }

    /// `offsets` counted from the row's start.
    private func fileOffsets(_ offsets: [UInt64]) -> [UInt64] {
        offsets.map { Self.start + $0 }
    }

    private func placeholders(at units: [Int]) -> [VirtualTextSpan] {
        units.map { VirtualTextSpan(units: $0..<$0 + 1, role: .placeholder) }
    }

    @Test func textAndByteOffsetsAreOfTheFile() {
        let row = row(Array("aé😀".utf8))
        #expect(row.text == "aé😀")
        #expect(row.byteOffsets == fileOffsets([0, 1, 3, 3, 7]))
        #expect(row.spans.isEmpty)
        #expect(row.label == .line(1))
    }

    @Test func emptyRowStillSaysWhereItIs() {
        let row = row([])
        #expect(row.text.isEmpty)
        #expect(row.bytes == Self.start..<Self.start)
    }

    @Test(
        arguments: [
            ("a\n", 1), ("a\r", 1), ("a\r\n", 1), ("a", 1), ("\r\n", 0),
        ], TextEncoding.allCases)
    func lineEndingStaysInTheTextPastTheContent(
        sample: (text: String, contentUnits: Int), encoding: TextEncoding
    ) throws {
        let bytes = try #require(sample.text.data(using: encoding.foundationEncoding))
        let row = row(Array(bytes), as: encoding)
        #expect(row.text == sample.text)
        #expect(row.contentUnitCount == sample.contentUnits)
        #expect(row.bytes == Self.start..<Self.start + UInt64(bytes.count))
    }

    @Test func eachByteOfATruncatedUTF8SequenceIsAPlaceholder() {
        let row = row([0x61, 0xE2, 0x82, 0x0A])
        #expect(row.text == "a\u{FFFD}\u{FFFD}\n")
        #expect(row.byteOffsets == fileOffsets([0, 1, 2, 3, 4]))
        #expect(row.spans == placeholders(at: [1, 2]))
    }

    @Test func replacementCharacterInTheFileIsNotAPlaceholder() {
        let row = row(Array("\u{FFFD}".utf8))
        #expect(row.byteOffsets == fileOffsets([0, 3]))
        #expect(row.spans.isEmpty)
    }

    @Test(arguments: [TextEncoding.utf16LittleEndian, .utf16BigEndian])
    func loneSurrogateAndOddByteArePlaceholders(encoding: TextEncoding) {
        let surrogate: [UInt8] = encoding == .utf16BigEndian ? [0xD8, 0x00] : [0x00, 0xD8]
        let row = row(surrogate + [0x61], as: encoding)
        #expect(row.text == "\u{FFFD}\u{FFFD}")
        #expect(row.byteOffsets == fileOffsets([0, 2, 3]))
        #expect(row.spans == placeholders(at: [0, 1]))
    }

    @Test func unmappedSingleByteIsAPlaceholder() {
        // Windows-1252 defines no 0x81; 0x80 is the euro sign.
        let row = row([0x80, 0x81], as: .windowsLatin1)
        #expect(row.text == "€\u{FFFD}")
        #expect(row.byteOffsets == fileOffsets([0, 1, 2]))
        #expect(row.spans == placeholders(at: [1]))
    }

    @Test(arguments: TextEncoding.allCases)
    func fullSegmentOfAnyBytesIsCovered(encoding: TextEncoding) {
        let bytes = (0..<LargeTextLimits.segmentByteCount).map { UInt8(truncatingIfNeeded: $0) }
        let row = row(bytes, as: encoding)
        #expect(row.byteOffsets.count == row.text.utf16.count + 1)
        #expect(row.byteOffsets == row.byteOffsets.sorted())
        #expect(row.bytes == Self.start..<Self.start + UInt64(bytes.count))
    }

    @Test func idTellsStartAndLengthApart() {
        func id(_ text: String, from start: UInt64) -> UInt64 {
            VirtualTextRow(
                decoding: Data(text.utf8), from: start, as: .utf8, label: .pending
            ).id
        }
        #expect(id("ab", from: 0) == id("ab", from: 0))
        #expect(Set([id("ab", from: 0), id("a", from: 0), id("ab", from: 1)]).count == 3)
        #expect(id("", from: 1) != id("a", from: 0))
    }
}
