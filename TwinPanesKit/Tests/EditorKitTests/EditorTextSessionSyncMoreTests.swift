import AppKit
import Foundation
import Testing
import TextEditKit

@testable import EditorKit
@testable import TwinPanesCore

/// More changes the session makes under the text view (D71, docs/spec/editors.md#editable-text-mode).
extension EditorTextSessionSyncTests {
    @Test func undoSelectsTheStepsBytesAsCharacters() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem("\u{65E5}\u{672C}\u{8A9E}\nabc\n")
        try type("x", replacing: NSRange(location: 0, length: 2), in: item)
        item.undoInText()
        await item.finishTextLoad()
        #expect(item.textView?.selectedRange == NSRange(location: 0, length: 2))
    }

    @Test func redoSelectsTheCaretAfterTheStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem("\u{65E5}\u{672C}\u{8A9E}\nabc\n")
        try type("x", replacing: NSRange(location: 0, length: 2), in: item)
        item.undoInText()
        await item.finishTextLoad()
        item.redoInText()
        await item.finishTextLoad()
        #expect(item.textView?.string == "x\u{8A9E}\nabc\n")
        #expect(item.textView?.selectedRange == NSRange(location: 1, length: 0))
    }

    @Test func undoingATypingBurstPutsTheCaretAtItsStart() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        try type("a", replacing: NSRange(location: 8, length: 0), in: item)
        try type("b", replacing: NSRange(location: 9, length: 0), in: item)
        item.undoInText()
        await item.finishTextLoad()
        #expect(item.textView?.selectedRange == NSRange(location: 8, length: 0))
        #expect(item.textView?.string == Self.longText)
    }

    @Test func rapidUndosEndAtTheLatestVersion() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        for line in 1...3 {
            let start = UInt64(line * 16)
            try item.session.replace(
                start..<start, with: Data("+".utf8), selectionBefore: start..<start,
                selectionAfter: (start + 1)..<(start + 1))
        }
        item.undoInText()
        item.undoInText()
        item.undoInText()
        await item.finishTextLoad()
        #expect(item.textView?.string == Self.longText)
        try await expectMatchesFreshLoad(item)
        #expect(try textController(item).latestLoad == loads)
    }

    @Test func aSessionEditWhileInTextKeepsTheCaretFarFromIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        let caret = try putCaretAtTheEnd(of: item)
        try item.session.replace(
            0..<1, with: Data("LL".utf8), selectionBefore: 0..<0, selectionAfter: 2..<2)
        await item.finishTextLoad()
        #expect(item.textView?.string.hasPrefix("LLine 0") == true)
        #expect(item.textView?.selectedRange == NSRange(location: caret.location + 1, length: 0))
        #expect(try textController(item).latestLoad == loads)
        try await expectMatchesFreshLoad(item)
    }

    @Test func aHexEditMadeWhileTheTextIsHiddenShowsOnSwitchingBack() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        item.setMode(.hex)
        item.isInsertMode = false
        item.hexView.go(to: 0)
        item.hexView.insertText("41")
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textView?.string.hasPrefix("Aine 0") == true)
        #expect(try textController(item).latestLoad == loads)
        try await expectMatchesFreshLoad(item)
    }

    @Test func aRevertUnderAnInputMethodCompositionShowsTheSavedText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        try type("XY", replacing: NSRange(location: 0, length: 0), in: item)
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 40, length: 0))
        textView.setMarkedText(
            "\u{4F60}", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: Self.insertAtSelection)
        item.session.revert()
        await item.finishTextLoad()
        #expect(!textView.hasMarkedText())
        #expect(textView.string == Self.longText)
        try await expectMatchesFreshLoad(item)
    }

    @Test func aWindowThatDoesNotFitTheShownTextLoadsAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        // The storage no longer matches the map, as if an edit went unannounced.
        item.textView?.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        try item.session.replace(
            16..<17, with: Data("L".utf8), selectionBefore: 16..<16, selectionAfter: 17..<17)
        await item.finishTextLoad()
        #expect(try textController(item).latestLoad == loads + 1)
        try await expectMatchesFreshLoad(item)
    }

    @Test func anOutsideChangeLoadsTheNewFileWithANotice() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        try Data("other\ntext\n".utf8).write(to: url)
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()
        #expect(item.textView?.string == "other\ntext\n")
        #expect(try textController(item).latestLoad == loads + 1)
        #expect(host.messages.contains(Self.loadingNotice))
    }

    @Test func anEditFromTheTextViewIsNotShownAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        try type("x", replacing: NSRange(location: 8, length: 0), in: item)
        await item.finishTextLoad()
        #expect(item.textRevision == item.contentRevision)
        #expect(item.textSync == nil)
        #expect(try textController(item).latestLoad == loads)
        #expect(!host.messages.contains(Self.loadingNotice))
    }
}
