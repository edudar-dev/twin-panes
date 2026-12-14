import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Which edits leave bytes next to them that a fresh decode may read differently
/// (`TextEditTranslator.unitsToDecodeAgain`, D70, D71, docs/spec/editors.md#editable-text-mode).
struct TextEditTranslatorDecodeAgainTests {
    /// E2 82 begin a character that `x` interrupts; 82 would end it. Placeholders are at
    /// units 0, 1 and 3.
    private static let interruptedBytes = Data([0xE2, 0x82, 0x78, 0x82])
    private static let deletionOfInterrupter = 2..<3

    private func units(
        _ range: Range<Int>, replacedWith text: String, in bytes: Data, as encoding: TextEncoding
    ) -> NeighbourUnits? {
        let decoded = TextDecoder.decode(bytes, as: encoding)
        let translator = TextEditTranslator(encoding: encoding, byteOrderMarkLength: 0)
        return translator.unitsToDecodeAgain(
            afterReplacing: range, with: TextReplacement(range, with: text),
            map: TextByteMap(decoded, encoding: encoding))
    }

    @Test func deletingBetweenTwoPlaceholdersTakesTheRunsOnBothSides() {
        #expect(
            units(
                Self.deletionOfInterrupter, replacedWith: "", in: Self.interruptedBytes,
                as: .utf8) == NeighbourUnits(before: 2, after: 1))
    }

    @Test func typingBetweenTwoPlaceholdersNeedsNoDecodingAgain() {
        #expect(
            units(
                Self.deletionOfInterrupter, replacedWith: "y", in: Self.interruptedBytes,
                as: .utf8) == nil)
    }

    @Test func deletingNextToOnePlaceholderNeedsNoDecodingAgain() {
        let bytes = Data([0xE2, 0x82, 0x78, 0x79])
        #expect(units(2..<3, replacedWith: "", in: bytes, as: .utf8) == nil)
    }

    @Test func deletingBetweenValidCharactersNeedsNoDecodingAgain() {
        #expect(units(1..<2, replacedWith: "", in: Data("abc".utf8), as: .utf8) == nil)
    }

    @Test func deletingBetweenPlaceholdersInASingleByteEncodingNeedsNoDecodingAgain() {
        #expect(
            units(
                Self.deletionOfInterrupter, replacedWith: "", in: Self.interruptedBytes,
                as: .windowsLatin1) == nil)
    }

    @Test func deletingBetweenTwoLoneSurrogatesInUTF16TakesBothAsAPair() {
        let loneHighThenLowAroundA: [UInt8] = [0x3D, 0xD8, 0x61, 0x00, 0x00, 0xDE]
        #expect(
            units(1..<2, replacedWith: "", in: Data(loneHighThenLowAroundA), as: .utf16LittleEndian)
                == NeighbourUnits(before: 1, after: 1))
    }

    @Test func typingAfterAnOddTrailingByteInUTF16TakesTheByteAndAllThatFollows() {
        let oddByteAfterA: [UInt8] = [0x61, 0x00, 0x62]
        #expect(
            units(2..<2, replacedWith: "\u{E9}", in: Data(oddByteAfterA), as: .utf16LittleEndian)
                == NeighbourUnits(before: 1, after: nil))
    }

    @Test func typingBeforeAnOddTrailingByteNeedsNoDecodingAgain() {
        let oddByteAfterA: [UInt8] = [0x61, 0x00, 0x62]
        #expect(
            units(1..<1, replacedWith: "\u{E9}", in: Data(oddByteAfterA), as: .utf16LittleEndian)
                == nil)
    }
}
