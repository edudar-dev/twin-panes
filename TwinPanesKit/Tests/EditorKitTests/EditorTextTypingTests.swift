import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit
@testable import TwinPanesCore

/// Typing in the text view reaches the session (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextTypingTests {
    static let fileBytes = Data("héllo\n".utf8)
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    private static let pause = EditorItem.typingPause + .seconds(1)

    @MainActor final class StatusSpy: WorkspaceHost {
        var messages: [String] = []
        func showStatus(_ message: String) { messages.append(message) }
    }

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextTypingTests-\(UUID().uuidString).txt")
    let host = StatusSpy()

    func makeItem(bytes: Data = fileBytes) throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        item.host = host
        return item
    }

    func showText(_ item: EditorItem) async throws -> TextModeViewController {
        item.setMode(.text)
        await item.finishTextLoad()
        return try #require(item.controller.textController)
    }

    private func type(_ text: String, at unit: Int, in controller: TextModeViewController) {
        controller.textView.setSelectedRange(NSRange(location: unit, length: 0))
        controller.textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    private func fileText(_ item: EditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    private func edit(_ at: UInt64, _ text: String, after: UInt64? = nil) -> TextByteEdit {
        let end = at + UInt64(text.utf8.count)
        return TextByteEdit(
            range: at..<at, bytes: Data(text.utf8), selectionBefore: (after ?? at)..<(after ?? at),
            selectionAfter: end..<end)
    }

    @Test func typingWritesTheByteIntoTheSessionAndMarksTheTabDirty() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        type("x", at: 2, in: text)
        #expect(try fileText(item) == "héxllo\n")
        #expect(item.isDirty)
        #expect(item.statusText.hasPrefix("Line 1, Column 4 · UTF-8 · LF · Size 8 bytes"))
        #expect(item.statusText.hasSuffix("Modified"))
    }

    @Test func typingDoesNotReloadTheText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        let loadsBefore = text.latestLoad
        type("x", at: 2, in: text)
        await item.finishTextLoad()
        #expect(text.latestLoad == loadsBefore)
        #expect(item.textRevision == item.contentRevision)
    }

    @Test func aSessionEditShowsInTheTextWithoutLoadingItAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        let loadsBefore = text.latestLoad
        try item.session.replace(
            0..<1, with: Data("J".utf8), selectionBefore: 0..<0, selectionAfter: 1..<1)
        await item.finishTextLoad()
        #expect(text.latestLoad == loadsBefore)
        #expect(text.textView.string == "Jéllo\n")
    }

    @Test func theHexViewHasTheTypedByteOnceYouSwitch() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        type("x", at: 2, in: text)
        item.setMode(.hex)
        #expect(item.hexView.layout.length == item.length)
        #expect(item.hexView.selection.cursor == 4)
    }

    @Test func quickKeystrokesAtTheCursorAreOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        type("a", at: 2, in: text)
        type("b", at: 3, in: text)
        #expect(try fileText(item) == "héabllo\n")
        _ = item.undo()
        #expect(try fileText(item) == "héllo\n")
        #expect(!item.canUndo)
    }

    @Test func aPauseStartsANewUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = try await showText(item)
        let start = ContinuousClock.now
        #expect(item.applyTextEdit(edit(3, "a"), now: start))
        #expect(item.applyTextEdit(edit(4, "b", after: 4), now: start + Self.pause))
        _ = item.undo()
        #expect(try fileText(item) == "héallo\n")
    }

    @Test func typingAtAnotherPositionStartsANewUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = try await showText(item)
        let start = ContinuousClock.now
        #expect(item.applyTextEdit(edit(3, "a"), now: start))
        #expect(item.applyTextEdit(edit(0, "b"), now: start))
        _ = item.undo()
        #expect(try fileText(item) == "héallo\n")
    }

    @Test func switchingModesEndsTheTypingBurst() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        type("a", at: 2, in: text)
        item.setMode(.hex)
        item.setMode(.text)
        await item.finishTextLoad()
        type("b", at: 3, in: text)
        _ = item.undo()
        #expect(try fileText(item) == "héallo\n")
    }

    @Test func undoingTheSessionAfterTypingReloadsTheText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try await showText(item)
        type("x", at: 2, in: text)
        item.controller.undo(nil)
        await item.finishTextLoad()
        #expect(text.textView.string == "héllo\n")
    }

    @Test func aCharacterTheEncodingCantHoldIsRefusedWithAStatusMessage() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let latin1 = Data("He said \u{201C}caf\u{E9}\u{201D} \u{2014} na\u{EF}ve.\n".utf8)
        let item = try makeItem(
            bytes: String(decoding: latin1, as: UTF8.self).data(using: .windowsCP1252) ?? latin1)
        let text = try await showText(item)
        type("日", at: 0, in: text)
        #expect(
            host.messages.last
                == "Can't type “日” in Windows-1252; Text › Convert to UTF-8… would allow it")
        #expect(!item.isDirty)
        #expect(!text.textView.string.hasPrefix("日"))
    }

    @Test func aReadOnlyFileIsNotEditable() async throws {
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        _ = try makeItem()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let item = try EditorItem(url: url)
        let text = try await showText(item)
        #expect(!text.textView.isEditable)
    }

    @Test func aWritableFileIsEditable() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let text = try await showText(try makeItem())
        #expect(text.textView.isEditable)
    }
}

/// Edits over several selections and Return in the session (D71, docs/spec/editors.md#editable-text-mode).
extension EditorTextTypingTests {
    /// Asks, changes the storage from the last range to the first and announces it, as AppKit
    /// does for an edit over several ranges.
    private func carets(_ first: Int, _ second: Int) -> [NSRange] {
        [NSRange(location: first, length: 0), NSRange(location: second, length: 0)]
    }

    private func changeSelections(
        _ ranges: [NSRange], with text: String, in controller: TextModeViewController
    ) {
        let view = controller.textView
        guard
            view.shouldChangeText(
                inRanges: ranges.map(NSValue.init(range:)),
                replacementStrings: ranges.map { _ in text })
        else { return }
        for range in ranges.reversed() {
            view.textStorage?.replaceCharacters(in: range, with: text)
        }
        view.didChangeText()
    }

    @Test func typingOverSeveralSelectionsIsOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab\ncd\n".utf8))
        let text = try await showText(item)
        changeSelections(carets(1, 4), with: "x", in: text)
        #expect(String(decoding: try item.read(0..<item.length), as: UTF8.self) == "axb\ncxd\n")
        _ = item.undo()
        #expect(String(decoding: try item.read(0..<item.length), as: UTF8.self) == "ab\ncd\n")
        #expect(!item.canUndo)
    }

    @Test func aMultiEditDoesNotExtendATypingBurst() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab\ncd\n".utf8))
        let text = try await showText(item)
        text.textView.setSelectedRange(NSRange(location: 1, length: 0))
        text.textView.insertText("y", replacementRange: Self.insertAtSelection)
        changeSelections(carets(2, 5), with: "x", in: text)
        _ = item.undo()
        #expect(String(decoding: try item.read(0..<item.length), as: UTF8.self) == "ayb\ncd\n")
    }

    @Test func typingAfterAMultiEditStartsANewUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab\ncd\n".utf8))
        let text = try await showText(item)
        changeSelections(carets(1, 4), with: "x", in: text)
        text.textView.setSelectedRange(NSRange(location: 2, length: 0))
        text.textView.insertText("z", replacementRange: Self.insertAtSelection)
        _ = item.undo()
        #expect(String(decoding: try item.read(0..<item.length), as: UTF8.self) == "axb\ncxd\n")
    }

    @Test func aMultiEditUndoesToTheFirstSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab\ncd\n".utf8))
        let text = try await showText(item)
        changeSelections(carets(1, 4), with: "x", in: text)
        let state = try #require(item.undo())
        #expect(state.selection == 1..<1)
    }

    @Test func returnInACRLFFileWritesCRLFAndAdvancesTheLine() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab\r\ncd\r\n".utf8))
        let text = try await showText(item)
        text.textView.setSelectedRange(NSRange(location: 1, length: 0))
        text.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(
            String(decoding: try item.read(0..<item.length), as: UTF8.self) == "a\r\nb\r\ncd\r\n")
        #expect(item.statusText.hasPrefix("Line 2, Column 1 · "))
    }

    // MARK: The final line ending (D-g)

    @Test func typingAtTheEndOfAFileWithoutAnEndingWritesItInTheSameStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab".utf8))
        let text = try await showText(item)
        type("x", at: 2, in: text)
        #expect(try fileText(item) == "abx\n")
        #expect(item.session.undoStack.undoCount == 1)
        #expect(text.textView.selectedRange() == NSRange(location: 3, length: 0))
        #expect(text.textView.string == "abx\n")
        _ = item.undo()
        #expect(try fileText(item) == "ab")
    }

    @Test func keystrokesAfterTheFirstAtTheEndStayInOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab".utf8))
        let text = try await showText(item)
        type("x", at: 2, in: text)
        type("y", at: 3, in: text)
        #expect(try fileText(item) == "abxy\n")
        _ = item.undo()
        #expect(try fileText(item) == "ab")
        #expect(!item.canUndo)
    }

    @Test func aHexEditAtTheEndOfAFileWithoutAnEndingAddsNothing() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab".utf8))
        _ = item.controller.view
        item.hexView.isInsertMode = true
        item.hexView.go(to: item.length)
        item.hexView.insertText("41")
        #expect(try fileText(item) == "abA")
    }

    @Test func aSessionReplaceAtTheEndOfAFileWithoutAnEndingAddsNothing() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("ab".utf8))
        try item.session.replace(
            2..<2, with: Data("x".utf8), selectionBefore: 2..<2, selectionAfter: 3..<3)
        #expect(try fileText(item) == "abx")
    }
}
