import Foundation
import Testing

@testable import TextEditKit

struct LineColumnTests {
    @Test(arguments: [
        ("7", LineColumn(line: 7, column: 1)),
        ("7:3", LineColumn(line: 7, column: 3)),
        ("  7 ", LineColumn(line: 7, column: 1)),
        (" 7 : 3 ", LineColumn(line: 7, column: 3)),
        ("\t7:3\n", LineColumn(line: 7, column: 3)),
        ("007:03", LineColumn(line: 7, column: 3)),
        ("99999999999999999999", LineColumn(line: .max, column: 1)),
    ])
    func readsALineAndAnOptionalColumn(input: String, expected: LineColumn) {
        #expect(LineColumn.parse(input) == .success(expected))
    }

    @Test(arguments: ["", "  ", "abc", "1.5", "+3", "1 2", "1:2:3", "3:", ":3", ":", "3:x", "0x10"])
    func refusesWhatIsNotANumberOrAPart(input: String) {
        #expect(LineColumn.parse(input) == .failure(.notANumber))
    }

    @Test(arguments: ["0", "-1", "0:1", "1:0", "3:-2", " -7 "])
    func refusesZeroAndNegativeNumbers(input: String) {
        #expect(LineColumn.parse(input) == .failure(.notPositive))
    }

    /// Lines: "ab" CRLF, "cd" LF, "😀é" (e + combining acute) "x" CR, "" (the last, empty line).
    private let text = "ab\r\ncd\n😀e\u{0301}x\r" as NSString

    private func offset(_ line: Int, _ column: Int = 1) -> Int {
        LineColumn(line: line, column: column).offset(
            in: text, lineStarts: LineStarts(text as String))
    }

    @Test func aLineStartsAtItsFirstCharacter() {
        #expect(offset(1) == 0)
        #expect(offset(2) == 4)
        #expect(offset(3) == 7)
        #expect(offset(4) == text.length)
    }

    @Test func aColumnCountsCharactersNotUnits() {
        #expect(offset(3, 2) == 7 + 2)  // after the emoji's two units
        #expect(offset(3, 3) == 7 + 2 + 2)  // after e and its combining mark
        #expect(offset(3, 4) == 7 + 2 + 2 + 1)
    }

    @Test func aColumnPastTheLineEndIsTheLineEndBeforeItsLineEnding() {
        #expect(offset(1, 99) == 2)  // before CRLF
        #expect(offset(2, 99) == 6)  // before LF
        #expect(offset(3, 99) == 7 + 2 + 2 + 1)  // before CR
        #expect(offset(1, 3) == 2)
    }

    @Test func aLinePastTheEndIsTheLastLine() {
        #expect(offset(99) == text.length)
        #expect(offset(99, 5) == text.length)
    }

    @Test func emptyTextHasOneEmptyLine() {
        let empty = "" as NSString
        let place = LineColumn(line: 5, column: 5)
        #expect(place.offset(in: empty, lineStarts: LineStarts("")) == 0)
    }

    @Test func aPlaceholderCountsAsOneCharacter() {
        let text = "a\u{FFFD}b" as NSString
        let place = LineColumn(line: 1, column: 3)
        #expect(place.offset(in: text, lineStarts: LineStarts(text as String)) == 2)
    }

    @Test func aVeryLongLineStopsAtTheScanLimit() {
        let text = String(repeating: "a", count: LineColumn.scanLimit * 2) as NSString
        let place = LineColumn(line: 1, column: text.length)
        #expect(
            place.offset(in: text, lineStarts: LineStarts(text as String)) == LineColumn.scanLimit)
    }
}
