import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Text typed at the end of a file without a final line ending brings the file's line
/// ending along, in the same edit (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeFinalLineEndingTests {
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    private static let utf16LittleEndianMark = "\u{FEFF}"

    let controller = TextModeViewController()
    let recorder = Recorder()

    @MainActor final class Recorder {
        var edits: [TextByteEdit] = []
        var acceptsEdits = true
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.edits.append(edit)
            return recorder.acceptsEdits
        }
    }

    private var textView: NSTextView { controller.textView }
    private var storageText: String { textView.textStorage?.string ?? "" }

    private func load(_ text: String, as encoding: String.Encoding = .utf8) async {
        await controller.load(InMemoryFile(data: text.data(using: encoding) ?? Data()))
    }

    private func type(_ text: String, at location: Int, length: Int = 0) {
        textView.setSelectedRange(NSRange(location: location, length: length))
        textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    private func typeAtEnd(_ text: String) {
        type(text, at: (storageText as NSString).length)
    }

    private var insertedTexts: [String] {
        recorder.edits.map { String(decoding: $0.bytes, as: UTF8.self) }
    }

    private var loaded: LoadedText? {
        if case .loaded(let loaded) = controller.loadState { return loaded }
        return nil
    }

    private func expectIndexesMatchStorage() throws {
        let loaded = try #require(loaded)
        let fresh = TextByteMap(
            TextDecoder.decode(Data(storageText.utf8), as: .utf8), encoding: .utf8)
        let characters = storageText as NSString
        #expect(loaded.lineStarts == LineStarts(storageText))
        for unit in 0...characters.length {
            #expect(
                loaded.byteMap.byteOffset(forUnit: unit, in: characters)
                    == fresh.byteOffset(forUnit: unit, in: characters), "unit \(unit)")
        }
    }

    private func expectTypingAtEnd(of text: String, adds ending: String) async {
        await load(text)
        typeAtEnd("x")
        #expect(insertedTexts == ["x" + ending])
        #expect(storageText == text + "x" + ending)
        #expect(textView.selectedRange() == NSRange(location: text.utf16.count + 1, length: 0))
    }

    // MARK: The rule

    @Test func insertingNonLineEndingTextAtTheEndNeedsOne() {
        let insert = TextReplacement(3..<3, with: "x")
        #expect(TextEditTranslator.leavesNoFinalLineEnding(insert, inTextOfLength: 3))
    }

    @Test func replacingTheTailWithNonLineEndingTextNeedsOne() {
        let replace = TextReplacement(1..<3, with: "x")
        #expect(TextEditTranslator.leavesNoFinalLineEnding(replace, inTextOfLength: 3))
    }

    @Test func textEndingInALineEndingNeedsNone() {
        for ending in ["\n", "\r", "\r\n", "x\n"] {
            let insert = TextReplacement(3..<3, with: ending)
            #expect(!TextEditTranslator.leavesNoFinalLineEnding(insert, inTextOfLength: 3))
        }
    }

    @Test func deletionsNeedNone() {
        let delete = TextReplacement(1..<3, with: "")
        #expect(!TextEditTranslator.leavesNoFinalLineEnding(delete, inTextOfLength: 3))
    }

    @Test func editsBeforeTheEndNeedNone() {
        let insert = TextReplacement(2..<2, with: "x")
        #expect(!TextEditTranslator.leavesNoFinalLineEnding(insert, inTextOfLength: 3))
    }

    // MARK: Typing at the end

    @Test func typingAtTheEndOfALFFileAddsLF() async {
        await expectTypingAtEnd(of: "ab\ncd", adds: "\n")
    }
    @Test func typingAtTheEndOfACRLFFileAddsCRLF() async {
        await expectTypingAtEnd(of: "ab\r\ncd", adds: "\r\n")
    }
    @Test func typingAtTheEndOfACRFileAddsCR() async {
        await expectTypingAtEnd(of: "ab\rcd", adds: "\r")
    }
    @Test func typingAtTheEndOfAMixedFileAddsTheMostCommonEnding() async {
        await expectTypingAtEnd(of: "a\r\nb\r\nc\nd", adds: "\r\n")
    }
    @Test func typingInAnEmptyFileAddsLF() async { await expectTypingAtEnd(of: "", adds: "\n") }

    @Test func theEditIsOneByteEditWithTheCursorBeforeTheEnding() async {
        await load("ab\r\ncd")
        typeAtEnd("x")
        let end: UInt64 = 6
        #expect(
            recorder.edits == [
                TextByteEdit(
                    range: end..<end, bytes: Data("x\r\n".utf8), selectionBefore: end..<end,
                    selectionAfter: end + 1..<end + 1)
            ])
    }

    @Test func utf16TextAddsTheEndingInTwoByteUnitsAfterTheByteOrderMark() async {
        await load(Self.utf16LittleEndianMark + "a\r\nb", as: .utf16LittleEndian)
        typeAtEnd("x")
        let end: UInt64 = 2 + 2 * 4
        #expect(
            recorder.edits == [
                TextByteEdit(
                    range: end..<end, bytes: Data([0x78, 0, 0x0D, 0, 0x0A, 0]),
                    selectionBefore: end..<end, selectionAfter: end + 2..<end + 2)
            ])
        #expect(storageText == "a\r\nbx\r\n")
    }

    @Test func theIndexesIncludeTheAddedEnding() async throws {
        await load("one\ntwo\r\nthree")
        typeAtEnd("x")
        try expectIndexesMatchStorage()
        #expect(controller.lineNumberRuler?.lineStarts == loaded?.lineStarts)
    }

    @Test func theAddedEndingHasTheTextsLook() async throws {
        await load("ab")
        typeAtEnd("x")
        let font = textView.textStorage?.attribute(.font, at: 3, effectiveRange: nil)
        let expected = textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil)
        #expect(font != nil && font as? NSFont == expected as? NSFont)
    }

    @Test func typingOnGoesBeforeTheEndingAndAddsNothing() async throws {
        await load("ab")
        typeAtEnd("x")
        type("y", at: 3)
        #expect(insertedTexts == ["x\n", "y"])
        #expect(storageText == "abxy\n")
        try expectIndexesMatchStorage()
    }

    @Test func typingAgainAfterDeletingTheEndingAddsItAgain() async {
        await load("ab\n")
        textView.setSelectedRange(NSRange(location: 2, length: 1))
        textView.delete(nil)
        #expect(storageText == "ab")
        typeAtEnd("x")
        #expect(insertedTexts.last == "x\n")
        #expect(storageText == "abx\n")
    }

    @Test func aRefusedEditAddsNothing() async {
        await load("ab")
        recorder.acceptsEdits = false
        typeAtEnd("x")
        #expect(storageText == "ab")
    }

    @Test func pastingMultiLineTextWithoutAnEndingAddsOne() async {
        await load("ab")
        typeAtEnd("1\n2\n3")
        #expect(insertedTexts == ["1\n2\n3\n"])
        #expect(storageText == "ab1\n2\n3\n")
    }

    @Test func replacingTheTailWithTextAddsTheEnding() async {
        await load("abc")
        type("x", at: 1, length: 2)
        #expect(insertedTexts == ["x\n"])
        #expect(storageText == "ax\n")
    }

    // MARK: No ending added

    @Test func textEndingInALineEndingAddsNothing() async {
        await load("ab")
        typeAtEnd("x\n")
        #expect(insertedTexts == ["x\n"])
        #expect(storageText == "abx\n")
    }

    @Test func returnAtTheEndInsertsOnlyItsOwnEnding() async {
        await load("a\r\nb")
        textView.setSelectedRange(NSRange(location: 4, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(insertedTexts == ["\r\n"])
        #expect(storageText == "a\r\nb\r\n")
    }

    @Test func typingBeforeTheEndAddsNothing() async {
        await load("abc")
        type("x", at: 1)
        #expect(insertedTexts == ["x"])
        #expect(storageText == "axbc")
    }

    @Test func deletingAtTheEndAddsNothing() async {
        await load("abc")
        textView.setSelectedRange(NSRange(location: 3, length: 0))
        textView.deleteBackward(nil)
        #expect(storageText == "ab")
        #expect(insertedTexts == [""])
    }

    @Test func aFileWithItsEndingKeepsItWhenTypingBeforeIt() async {
        await load("ab\n")
        type("x", at: 2)
        #expect(insertedTexts == ["x"])
    }

    @Test func aReadOnlyViewAddsNothing() async {
        await load("ab")
        controller.canEdit = false
        typeAtEnd("x")
        #expect(storageText == "ab")
        #expect(recorder.edits.isEmpty)
    }
}
