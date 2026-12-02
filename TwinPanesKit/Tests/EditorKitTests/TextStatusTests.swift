import Foundation
import Testing
import TextEditKit

@testable import EditorKit
@testable import TwinPanesCore

@Suite struct TextStatusTests {
    /// A family emoji is one character made of seven UTF-16 units.
    static let family = "👨‍👩‍👧"

    func selection(of text: String, _ range: NSRange? = nil) -> TextStatus.Selection {
        let characters = text as NSString
        return TextStatus.selection(
            in: characters, range: range ?? NSRange(location: 0, length: characters.length))
    }

    @Test func selectionCountsCharactersNotBytes() {
        #expect(selection(of: "héllo").characterCount == 5)
    }

    @Test func selectionCountsAJoinedEmojiAsOneCharacter() {
        #expect(selection(of: Self.family).characterCount == 1)
    }

    @Test func selectionCountsOnlyTheSelectedRange() {
        #expect(selection(of: "héllo", NSRange(location: 1, length: 2)).characterCount == 2)
    }

    @Test func aShortSelectionIsNotTruncated() {
        #expect(!selection(of: "héllo").isTruncated)
    }

    @Test func aSelectionPastTheLimitIsCountedUpToTheLimit() {
        let text = String(repeating: "a", count: TextStatus.selectionCountLimit + 50)
        let counted = selection(of: text)
        #expect(counted.isTruncated)
        #expect(counted.characterCount == TextStatus.selectionCountLimit)
    }

    @Test func aSelectionOfExactlyTheLimitIsNotTruncated() {
        let text = String(repeating: "a", count: TextStatus.selectionCountLimit)
        #expect(!selection(of: text).isTruncated)
    }

    @Test func encodingsHaveTheirUsualNames() {
        let names = TextEncoding.allCases.map(TextStatus.name(of:))
        #expect(
            names == ["UTF-8", "UTF-16 LE", "UTF-16 BE", "Windows-1252", "ISO-8859-1", "Mac Roman"])
    }

    @Test func aFileWithOneKindOfLineEndingNamesIt() {
        #expect(TextStatus.name(of: LineEndingCounts(lf: 3)) == "LF")
        #expect(TextStatus.name(of: LineEndingCounts(crlf: 3)) == "CRLF")
        #expect(TextStatus.name(of: LineEndingCounts(cr: 3)) == "CR")
    }

    @Test func aFileWithoutLineEndingsIsLF() {
        #expect(TextStatus.name(of: LineEndingCounts()) == "LF")
    }

    @Test func aFileWithSeveralKindsIsMixed() {
        #expect(TextStatus.name(of: LineEndingCounts(lf: 5, crlf: 1)) == "Mixed")
    }

    @Test func partsListSelectionEncodingAndLineEnding() {
        let status = TextStatus(
            selection: .init(characterCount: 40, isTruncated: false), encoding: .utf8,
            lineEndings: LineEndingCounts(lf: 2))
        #expect(status.parts == ["Selected 40 characters", "UTF-8", "LF"])
    }

    @Test func oneSelectedCharacterIsSingular() {
        let status = TextStatus(
            selection: .init(characterCount: 1, isTruncated: false), encoding: nil,
            lineEndings: nil)
        #expect(status.parts == ["Selected 1 character"])
    }

    @Test func anEmptySelectionIsLeftOut() {
        let status = TextStatus(
            selection: .empty, encoding: .windowsLatin1, lineEndings: LineEndingCounts(crlf: 1))
        #expect(status.parts == ["Windows-1252", "CRLF"])
    }

    @Test func aTruncatedCountSaysAtLeast() {
        let status = TextStatus(
            selection: .init(characterCount: 100_000, isTruncated: true), encoding: nil,
            lineEndings: nil)
        #expect(status.parts == ["Selected at least 100,000 characters"])
    }

    @Test func beforeTheTextLoadsOnlyTheSelectionShows() {
        let status = TextStatus(selection: .empty, encoding: nil, lineEndings: nil)
        #expect(status.parts.isEmpty)
    }

    func position(
        of text: String, caret: Int
    ) -> TextStatus.Position {
        TextStatus.position(
            ofCaret: caret, in: text as NSString, lineStarts: LineStarts(text))
    }

    @Test func theCaretAtTheStartIsLine1Column1() {
        #expect(
            position(of: "abc\ndef", caret: 0)
                == .init(line: 1, column: 1, isColumnTruncated: false))
    }

    @Test func aColumnCountsCharactersNotUTF16Units() {
        let text = "héllo😀x"
        let caret = ("héllo😀" as NSString).length
        #expect(position(of: text, caret: caret).column == 7)
    }

    @Test func aJoinedEmojiIsOneColumn() {
        let text = Self.family + "x"
        #expect(position(of: text, caret: (Self.family as NSString).length).column == 2)
    }

    @Test func aCaretAfterALineEndingIsColumn1OfTheNextLine() {
        for text in ["ab\ncd", "ab\r\ncd", "ab\rcd"] {
            let caret = (text as NSString).length - 2
            #expect(
                position(of: text, caret: caret)
                    == .init(line: 2, column: 1, isColumnTruncated: false),
                "\(text.debugDescription)")
        }
    }

    @Test func aCaretAtALineEndIsOnePastItsLastCharacter() {
        #expect(
            position(of: "abc\ndef", caret: 3)
                == .init(line: 1, column: 4, isColumnTruncated: false))
    }

    @Test func aCaretOnALastLineWithoutALineEndingIsAtItsEnd() {
        #expect(
            position(of: "ab\ncde", caret: 6) == .init(line: 2, column: 4, isColumnTruncated: false)
        )
    }

    @Test func aCaretAfterAFinalLineEndingIsOnAnEmptyLastLine() {
        #expect(
            position(of: "ab\n", caret: 3) == .init(line: 2, column: 1, isColumnTruncated: false))
    }

    @Test func aCaretInEmptyTextIsLine1Column1() {
        #expect(position(of: "", caret: 0) == .init(line: 1, column: 1, isColumnTruncated: false))
    }

    @Test func aReplacementCharacterCountsAsOneColumn() {
        #expect(position(of: "a\u{FFFD}b", caret: 2).column == 3)
    }

    @Test func aColumnPastTheLimitIsCountedUpToTheLimit() {
        let text = String(repeating: "a", count: TextStatus.columnCountLimit + 50)
        let found = position(of: text, caret: (text as NSString).length)
        #expect(found.isColumnTruncated)
        #expect(found.column == TextStatus.columnCountLimit + 1)
    }

    @Test func aColumnOfExactlyTheLimitIsNotTruncated() {
        let text = String(repeating: "a", count: TextStatus.columnCountLimit)
        #expect(!position(of: text, caret: (text as NSString).length).isColumnTruncated)
    }

    @Test func thePositionHeadsTheStatusParts() {
        let status = TextStatus(
            position: .init(line: 1_200, column: 5, isColumnTruncated: false),
            selection: .init(characterCount: 40, isTruncated: false), encoding: nil,
            lineEndings: nil)
        #expect(status.parts == ["Line 1,200, Column 5", "Selected 40 characters"])
    }

    @Test func aTruncatedColumnSaysAtLeast() {
        let status = TextStatus(
            position: .init(line: 1, column: 100_001, isColumnTruncated: true),
            selection: .empty, encoding: nil, lineEndings: nil)
        #expect(status.parts == ["Line 1, Column at least 100,001"])
    }
}

@Suite struct TextStatusRefusalMessageTests {
    func message(_ character: Character, _ encoding: TextEncoding) -> String {
        TextStatus.refusalMessage(
            for: UnencodableCharacter(character: character, encoding: encoding))
    }

    @Test func theMessageNamesTheCharacterTheEncodingAndConvertToUTF8() {
        #expect(
            message("日", .isoLatin1)
                == "Can't type “日” in ISO-8859-1; Text › Convert to UTF-8… would allow it")
    }

    @Test func aCharacterOutsideTheBasicPlaneIsShownAsItself() {
        #expect(message("\u{1F600}", .windowsLatin1).contains("“\u{1F600}”"))
    }

    @Test func aControlCharacterIsNamedByItsCodePoint() {
        #expect(message("\u{7}", .macRoman).hasPrefix("Can't type U+0007 in Mac Roman"))
    }

    @Test func aCharacterOfSeveralScalarsListsEveryCodePointWhenNoneShows() {
        #expect(message("\r\n", .macRoman).hasPrefix("Can't type U+000D U+000A in Mac Roman"))
    }

    @Test func aUTF8FileIsNotOfferedTheConversion() {
        #expect(!message("\u{FFFF}", .utf8).contains("Convert to UTF-8"))
    }
}
