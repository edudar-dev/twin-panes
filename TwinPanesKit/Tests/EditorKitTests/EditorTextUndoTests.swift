import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit
@testable import TwinPanesCore

/// Edit › Undo and Redo reach the session from the focused text view, and the text follows
/// it (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextUndoTests {
    private static let fileBytes = Data("héllo\n".utf8)
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    private static let undo = #selector(HexEditorActions.undo(_:))
    private static let redo = #selector(HexEditorActions.redo(_:))

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextUndoTests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    /// A tab in Text with its text view focused in a window, so actions travel the real
    /// responder chain.
    private func makeFocusedItem(bytes: Data = fileBytes) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        #expect(window.makeFirstResponder(textView))
        return item
    }

    /// Sends `action` as a nil-targeted menu action would travel; false if nothing in the
    /// responder chain takes it.
    @discardableResult
    private func send(_ action: Selector) -> Bool {
        guard let target = CommandDispatcher.target(for: action, in: window) else { return false }
        return NSApp.sendAction(action, to: target, from: nil)
    }

    private func menuItem(_ action: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: "", action: action, keyEquivalent: "")
        let target = CommandDispatcher.target(for: action, in: window)
        _ = (target as? NSMenuItemValidation)?.validateMenuItem(menuItem)
        return menuItem
    }

    private func isEnabled(_ action: Selector) -> Bool {
        let probe = NSMenuItem(title: "", action: action, keyEquivalent: "")
        let target = CommandDispatcher.target(for: action, in: window)
        return (target as? NSMenuItemValidation)?.validateMenuItem(probe) ?? false
    }

    private func type(_ text: String, at unit: Int, in item: EditorItem) throws {
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: unit, length: 0))
        textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    private func fileText(_ item: EditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    @Test func undoRestoresTheTextTheBytesAndTheSelectionOfTheStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        try type("x", at: 2, in: item)
        #expect(send(Self.undo))
        await item.finishTextLoad()
        #expect(item.textView?.string == "héllo\n")
        #expect(try fileText(item) == "héllo\n")
        #expect(item.textView?.selectedRange == NSRange(location: 2, length: 0))
        #expect(!item.isDirty)
        #expect(!item.statusText.hasSuffix("Modified"))
    }

    @Test func redoRestoresTheEditAndItsSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        try type("x", at: 2, in: item)
        send(Self.undo)
        await item.finishTextLoad()
        #expect(send(Self.redo))
        await item.finishTextLoad()
        #expect(item.textView?.string == "héxllo\n")
        #expect(try fileText(item) == "héxllo\n")
        #expect(item.textView?.selectedRange == NSRange(location: 3, length: 0))
        #expect(item.isDirty)
    }

    @Test func theMenuItemsFollowTheSessionWithHexTitles() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        #expect(!isEnabled(Self.undo) && !isEnabled(Self.redo))
        #expect(menuItem(Self.undo).title == "Undo" && menuItem(Self.redo).title == "Redo")
        try type("x", at: 2, in: item)
        #expect(isEnabled(Self.undo) && !isEnabled(Self.redo))
        #expect(menuItem(Self.undo).title == "Undo Typing")
        send(Self.undo)
        await item.finishTextLoad()
        #expect(!isEnabled(Self.undo) && isEnabled(Self.redo))
        #expect(menuItem(Self.redo).title == "Redo Typing")
    }

    @Test func undoAtTheStartOfHistoryChangesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        let loads = item.controller.textController?.latestLoad
        send(Self.undo)
        await item.finishTextLoad()
        #expect(item.controller.textController?.latestLoad == loads)
        #expect(item.textView?.string == "héllo\n" && !item.isDirty)
    }

    @Test func aTypingBurstUndoesAsOneStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        try type("a", at: 2, in: item)
        try type("b", at: 3, in: item)
        try type("c", at: 4, in: item)
        send(Self.undo)
        await item.finishTextLoad()
        #expect(try fileText(item) == "héllo\n" && !item.canUndo)
    }

    @Test(arguments: [
        (#selector(NSResponder.insertNewline(_:)), "hé\nllo\n"),
        (#selector(NSResponder.insertTab(_:)), "hé\tllo\n"),
    ])
    func aReturnOrTabEditUndoes(command: Selector, typed: String) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        textView.doCommand(by: command)
        #expect(try fileText(item) == typed)
        send(Self.undo)
        await item.finishTextLoad()
        #expect(try fileText(item) == "héllo\n" && textView.string == "héllo\n")
    }

    @Test func aMultiRangeEditUndoesAsOneStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        let textView = try #require(item.textView)
        let ranges = [NSRange(location: 2, length: 0), NSRange(location: 4, length: 0)]
        let values = ranges.map(NSValue.init(range:))
        #expect(textView.shouldChangeText(inRanges: values, replacementStrings: ["-", "-"]))
        for range in ranges.reversed() {
            textView.textStorage?.replaceCharacters(in: range, with: "-")
        }
        textView.didChangeText()
        #expect(try fileText(item) == "hé-ll-o\n")
        send(Self.undo)
        await item.finishTextLoad()
        #expect(try fileText(item) == "héllo\n" && textView.string == "héllo\n")
    }

    @Test func aHexEditUndoneInTextShowsTheOriginalText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        item.setMode(.hex)
        item.isInsertMode = false
        item.hexView.go(to: 0)
        item.hexView.insertText("41")
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textView?.string == "Aéllo\n")
        send(Self.undo)
        await item.finishTextLoad()
        #expect(item.textView?.string == "héllo\n" && !item.isDirty)
    }

    @Test func undoDuringAnInputMethodCompositionCommitsItThenUndoesIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        textView.setMarkedText(
            "你", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: Self.insertAtSelection)
        send(Self.undo)
        await item.finishTextLoad()
        #expect(!textView.hasMarkedText())
        #expect(try textView.string == "héllo\n" && fileText(item) == "héllo\n")
        #expect(!item.canUndo && item.canRedo)
    }

    @Test func revertInTextShowsTheSavedText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem()
        try type("x", at: 2, in: item)
        item.session.revert()
        await item.finishTextLoad()
        #expect(try item.textView?.string == "héllo\n" && fileText(item) == "héllo\n")
        #expect(!item.isDirty && !item.canUndo)
    }

    @Test func theIndexesAfterUndoMatchAFreshLoad() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeFocusedItem(bytes: Data("a\nbé\r\nc".utf8))
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        send(Self.undo)
        await item.finishTextLoad()
        let fresh = TextModeViewController()
        await fresh.load(item.snapshot)
        guard case .loaded(let undone) = item.controller.textController?.loadState,
            case .loaded(let reloaded) = fresh.loadState
        else {
            Issue.record("both texts load")
            return
        }
        #expect(undone.lineStarts == reloaded.lineStarts)
        #expect(undone.byteMap.byteCount == reloaded.byteMap.byteCount)
        let characters = textView.string as NSString
        for byte in 0...reloaded.byteMap.byteCount {
            #expect(
                undone.byteMap.unitOffset(forByte: byte, in: characters)
                    == reloaded.byteMap.unitOffset(forByte: byte, in: characters))
        }
    }
}
