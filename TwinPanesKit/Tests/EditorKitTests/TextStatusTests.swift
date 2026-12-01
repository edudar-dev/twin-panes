import Foundation
import Testing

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
}
