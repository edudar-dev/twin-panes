import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private let utf16LittleEndianMark: [UInt8] = [0xFF, 0xFE]

/// A file's bytes decoded in `encoding`, with the indexes the translator keeps in step.
private struct Subject {
    let encoding: TextEncoding
    let mark: [UInt8]
    let body: [UInt8]
    let text: NSString
    var map: TextByteMap
    var lineStarts: LineStarts

    init(_ body: [UInt8], _ encoding: TextEncoding = .utf8, mark: [UInt8] = []) {
        self.encoding = encoding
        self.mark = mark
        self.body = body
        let decoded = TextDecoder.decode(Data(body), as: encoding)
        text = NSString(string: decoded.text)
        map = TextByteMap(decoded, encoding: encoding)
        lineStarts = LineStarts(decoded.text)
    }

    var translator: TextEditTranslator {
        TextEditTranslator(encoding: encoding, byteOrderMarkLength: mark.count)
    }

    func translate(_ parts: (Range<Int>, String)...) throws -> [RangeReplacement] {
        try translator.translate(edit(parts), in: text, map: map).get()
    }

    func edit(_ parts: [(Range<Int>, String)]) throws -> TextEdit {
        try #require(TextEdit(parts.map { TextReplacement($0.0, with: $0.1) }))
    }
}

@Suite struct TextEditTranslatorTests {
    private func replacement(_ range: Range<UInt64>, _ bytes: [UInt8]) -> RangeReplacement {
        RangeReplacement(range, with: Data(bytes))
    }

    @Test func insertsAtTheMappedByteInUTF8() throws {
        let subject = Subject(Array("a\u{E9}b".utf8))
        #expect(try subject.translate((2..<2, "X")) == [replacement(3..<3, [0x58])])
    }

    @Test func deletesAMultiByteCharacter() throws {
        let subject = Subject(Array("a\u{20AC}b".utf8))
        #expect(try subject.translate((1..<2, "")) == [replacement(1..<4, [])])
    }

    @Test func replacesAcrossCharactersOfDifferentWidths() throws {
        let subject = Subject(Array("\u{E9}\u{20AC}z".utf8))
        #expect(try subject.translate((0..<2, "q")) == [replacement(0..<5, [0x71])])
    }

    @Test func addsTheByteOrderMarkLengthAndNeverTouchesIt() throws {
        let body: [UInt8] = [0x61, 0x00, 0x62, 0x00]
        let subject = Subject(body, .utf16LittleEndian, mark: utf16LittleEndianMark)
        #expect(try subject.translate((1..<1, "X")) == [replacement(4..<4, [0x58, 0x00])])
        #expect(try subject.translate((0..<0, "X")) == [replacement(2..<2, [0x58, 0x00])])
    }

    @Test func encodesUTF16BigEndianWithoutAMark() throws {
        let subject = Subject([0x00, 0x61], .utf16BigEndian)
        #expect(try subject.translate((1..<1, "\u{20AC}")) == [replacement(2..<2, [0x20, 0xAC])])
    }

    @Test(arguments: [
        (TextEncoding.windowsLatin1, UInt8(0xE9)), (.isoLatin1, 0xE9), (.macRoman, 0x8E),
    ])
    func encodesInSingleByteEncodings(encoding: TextEncoding, byte: UInt8) throws {
        let subject = Subject([0x61], encoding)
        #expect(try subject.translate((1..<1, "\u{E9}")) == [replacement(1..<1, [byte])])
    }

    @Test func deletingAPlaceholderDeletesExactlyItsBytes() throws {
        let subject = Subject([0x61, 0xFF, 0x62])
        #expect(try subject.translate((1..<2, "")) == [replacement(1..<2, [])])
    }

    @Test func deletingAnUnpairedSurrogatePlaceholderDeletesBothBytes() throws {
        let subject = Subject([0x61, 0x00, 0x00, 0xD8, 0x62, 0x00], .utf16LittleEndian)
        #expect(try subject.translate((1..<2, "")) == [replacement(2..<4, [])])
    }

    @Test func replacingAcrossSeveralPlaceholdersCoversAllTheirBytes() throws {
        let subject = Subject([0xFF, 0x61, 0xFE, 0x62])
        #expect(try subject.translate((0..<3, "x")) == [replacement(0..<3, [0x78])])
    }

    @Test func aBoundaryInsideASurrogatePairWidensToTheWholeCharacter() throws {
        let subject = Subject(Array("a\u{1F600}b".utf8))
        #expect(try subject.translate((2..<3, "")) == [replacement(1..<5, [])])
        #expect(try subject.translate((1..<2, "")) == [replacement(1..<5, [])])
    }

    @Test func editsEmptyTextAndBothEnds() throws {
        let empty = Subject([])
        #expect(try empty.translate((0..<0, "x")) == [replacement(0..<0, [0x78])])
        let subject = Subject(Array("ab".utf8))
        #expect(try subject.translate((0..<0, "x")) == [replacement(0..<0, [0x78])])
        #expect(try subject.translate((2..<2, "x")) == [replacement(2..<2, [0x78])])
    }

    @Test func translatesSeveralRangesInOrderAgainstTheOriginalOffsets() throws {
        let body: [UInt8] = [0x61, 0x00, 0x62, 0x00, 0x63, 0x00]
        let subject = Subject(body, .utf16LittleEndian, mark: utf16LittleEndianMark)
        let byteEdits = try subject.translate((0..<1, "X"), (2..<3, ""))
        #expect(byteEdits == [replacement(2..<4, [0x58, 0x00]), replacement(6..<8, [])])
    }

    @Test func anEncodingThatCantHoldTheTextRefusesTheWholeEdit() throws {
        let subject = Subject(Array("ab".utf8), .windowsLatin1)
        let edit = try subject.edit([(0..<1, "x"), (2..<2, "a\u{1F600}")])
        let result = subject.translator.translate(edit, in: subject.text, map: subject.map)
        guard case .failure(let refusal) = result else {
            Issue.record("expected a refusal, got \(result)")
            return
        }
        #expect(refusal.character == "\u{1F600}")
        #expect(refusal.encoding == .windowsLatin1)
    }

    @Test func rejectsUnsortedOrOverlappingRanges() {
        #expect(
            TextEdit([TextReplacement(2..<3, with: ""), TextReplacement(0..<1, with: "")]) == nil)
        #expect(
            TextEdit([TextReplacement(0..<3, with: ""), TextReplacement(2..<4, with: "")]) == nil)
        #expect(TextEdit([TextReplacement(-1..<0, with: "")]) == nil)
    }

    @Test func acceptsTouchingRangesAndInsertsAtOneOffset() {
        #expect(
            TextEdit([TextReplacement(0..<2, with: ""), TextReplacement(2..<3, with: "")]) != nil)
        #expect(
            TextEdit([TextReplacement(1..<1, with: "a"), TextReplacement(1..<1, with: "b")]) != nil)
    }

    @Test func insertingBetweenCRAndLFSplitsTheBreak() throws {
        var subject = Subject(Array("a\r\nb".utf8))
        let edit = try subject.edit([(2..<2, "x")])
        let after = NSString(string: "a\rx\nb")
        subject.translator.apply(
            edit, to: &subject.map, lineStarts: &subject.lineStarts, oldText: subject.text,
            newText: after)
        #expect(subject.lineStarts == LineStarts("a\rx\nb"))
        #expect(subject.map.byteOffset(forUnit: 4, in: after) == 4)
    }

    @Test func deletingTheLFJoinsTheBreakWithTheNextCR() throws {
        var subject = Subject(Array("a\r\n\rb".utf8))
        let edit = try subject.edit([(2..<3, "")])
        let after = NSString(string: "a\r\rb")
        subject.translator.apply(
            edit, to: &subject.map, lineStarts: &subject.lineStarts, oldText: subject.text,
            newText: after)
        #expect(subject.lineStarts == LineStarts("a\r\rb"))
        #expect(subject.map.byteCount == 4)
    }

    @Test func applyingSeveralRangesMatchesFreshIndexes() throws {
        var subject = Subject(Array("one\ntwo\r\nthree".utf8))
        let edit = try subject.edit([(0..<3, "1\n"), (4..<7, ""), (8..<8, "\r")])
        let after = NSString(string: "1\n\n\r\r\nthree")
        subject.translator.apply(
            edit, to: &subject.map, lineStarts: &subject.lineStarts, oldText: subject.text,
            newText: after)
        #expect(subject.lineStarts == LineStarts(after as String))
        #expect(subject.map.byteCount == after.length)
        #expect(subject.map.byteOffset(forUnit: 5, in: after) == 5)
    }
}
