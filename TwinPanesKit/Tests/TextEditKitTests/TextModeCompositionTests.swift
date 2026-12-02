import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Marked text (an input method's composition) changes the storage but not the session: a
/// commit reaches it once, a cancel never does (`docs/plans/M9a.md`, D-e).
@MainActor
struct TextModeCompositionTests {
    private static let noReplacement = NSRange(location: NSNotFound, length: 0)
    private static let caretInMarkedText = NSRange(location: 1, length: 0)

    let controller = TextModeViewController()
    let recorder = Recorder()

    @MainActor final class Recorder {
        var edits: [TextByteEdit] = []
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.edits.append(edit)
            return true
        }
    }

    private var textView: NSTextView { controller.textView }
    private var storageText: String { textView.textStorage?.string ?? "" }

    private func load(_ text: String) async {
        await controller.load(InMemoryFile(data: Data(text.utf8)))
    }

    private func mark(_ text: String) {
        textView.setMarkedText(
            text, selectedRange: Self.caretInMarkedText, replacementRange: Self.noReplacement)
    }

    private func select(_ location: Int, length: Int = 0) {
        textView.setSelectedRange(NSRange(location: location, length: length))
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

    // MARK: Commit

    @Test func committingWithInsertTextSendsTheCommittedStringOnce() async throws {
        await load("abc\n")
        select(1)
        mark("n")
        mark("ni")
        mark("你")
        #expect(recorder.edits.isEmpty)
        #expect(textView.hasMarkedText())
        textView.insertText("你", replacementRange: Self.noReplacement)
        #expect(recorder.edits.count == 1)
        #expect(recorder.edits.first?.range == 1..<1)
        #expect(insertedTexts == ["你"])
        #expect(storageText == "a你bc\n")
        #expect(!textView.hasMarkedText())
        try expectIndexesMatchStorage()
    }

    @Test func committingWithUnmarkTextKeepsTheMarkedStringAsCommitted() async throws {
        await load("abc\n")
        select(3)
        mark("ni")
        mark("你")
        textView.unmarkText()
        #expect(insertedTexts == ["你"])
        #expect(storageText == "abc你\n")
        try expectIndexesMatchStorage()
    }

    @Test func aCommitPutsTheCursorAfterTheCommittedText() async {
        await load("abc\n")
        select(1)
        mark("你")
        textView.unmarkText()
        #expect(textView.selectedRange() == NSRange(location: 2, length: 0))
        #expect(recorder.edits.first?.selectionAfter == 4..<4)
    }

    @Test func composingOverASelectionReplacesItOnceAtTheCommit() async throws {
        await load("abc\n")
        select(1, length: 1)
        mark("k")
        mark("か")
        #expect(recorder.edits.isEmpty)
        textView.unmarkText()
        #expect(recorder.edits.count == 1)
        #expect(recorder.edits.first?.range == 1..<2)
        #expect(recorder.edits.first?.selectionBefore == 1..<2)
        #expect(insertedTexts == ["か"])
        #expect(storageText == "aかc\n")
        try expectIndexesMatchStorage()
    }

    @Test func committingAtTheEndOfAFileWithoutAFinalLineEndingAddsItInTheSameEdit() async throws {
        await load("abc")
        select(3)
        mark("你")
        textView.unmarkText()
        #expect(insertedTexts == ["你\n"])
        #expect(storageText == "abc你\n")
        #expect(textView.selectedRange() == NSRange(location: 4, length: 0))
        try expectIndexesMatchStorage()
    }

    @Test func endCompositionCommitsWhatIsMarked() async {
        await load("abc\n")
        select(1)
        mark("你")
        controller.endComposition()
        #expect(insertedTexts == ["你"])
        #expect(!textView.hasMarkedText())
    }

    // MARK: Cancel

    @Test func cancelByClearingTheMarkedTextSendsNothing() async throws {
        await load("abc\n")
        select(1)
        mark("k")
        mark("")
        textView.unmarkText()
        #expect(recorder.edits.isEmpty)
        #expect(storageText == "abc\n")
        #expect(textView.selectedRange() == NSRange(location: 1, length: 0))
        try expectIndexesMatchStorage()
    }

    @Test func cancelOverASelectionRestoresTheTextAndTheSelection() async throws {
        await load("abc\n")
        select(1, length: 1)
        mark("k")
        #expect(storageText == "akc\n")
        mark("")
        textView.unmarkText()
        #expect(recorder.edits.isEmpty)
        #expect(storageText == "abc\n")
        #expect(textView.selectedRange() == NSRange(location: 1, length: 1))
        try expectIndexesMatchStorage()
    }

    @Test func unmarkingTextThatEqualsWhatItReplacedSendsNothing() async {
        await load("abc\n")
        select(1, length: 1)
        mark("b")
        textView.unmarkText()
        #expect(recorder.edits.isEmpty)
        #expect(storageText == "abc\n")
    }

    // MARK: Changes from outside

    @Test func reloadingWhileComposingDropsTheCompositionWithoutSendingIt() async throws {
        await load("abc\n")
        select(1)
        mark("你")
        await load("xyz\n")
        #expect(recorder.edits.isEmpty)
        #expect(storageText == "xyz\n")
        #expect(!textView.hasMarkedText())
        select(1)
        textView.insertText("q", replacementRange: Self.noReplacement)
        #expect(insertedTexts == ["q"])
        try expectIndexesMatchStorage()
    }
}
