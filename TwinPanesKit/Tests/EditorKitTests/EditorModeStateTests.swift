import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

/// The mode an editor tab comes back in after a relaunch (D69, docs/spec/editors.md#editor-item-and-mode-routing).
@MainActor
@Suite(.serialized) struct EditorModeStateTests {

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorModeStateTests-\(UUID().uuidString).txt")
    let item: EditorItem

    init() throws {
        try Data("hello\n".utf8).write(to: url)
        item = try EditorItem(url: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: url) }

    func savedState() throws -> EditorState {
        let state = try #require(item.restorableState)
        return try #require(EditorItem.editorState(from: state))
    }

    func restoredTab(_ state: EditorState) async -> EditorItem {
        let tab = EditorItem(session: item.session)
        tab.restoreView(state)
        await tab.finishTextLoad()
        return tab
    }

    @Test func theStateVersionIsFour() {
        #expect(EditorItem.stateVersion == 4)
    }

    @Test(arguments: [EditorMode.text, .hex])
    func theSavedModeComesBack(mode: EditorMode) async throws {
        defer { cleanUp() }
        item.setMode(mode)
        await item.finishTextLoad()
        let tab = await restoredTab(try savedState())
        #expect(tab.mode == mode)
    }

    @Test func legacyVersionThreeMarkdownStateRestoresInTextWithDefaults() async throws {
        defer { cleanUp() }
        let mdURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorModeStateTests-\(UUID().uuidString).md")
        try Data("# Hi\n".utf8).write(to: mdURL)
        defer { try? FileManager.default.removeItem(at: mdURL) }
        let mdItem = try EditorItem(url: mdURL)
        mdItem.setMode(.text)
        await mdItem.finishTextLoad()
        let v4 = try #require(mdItem.restorableState)
        var state = try #require(EditorItem.editorState(from: v4))
        state.mode = "markdown"
        state.markdownLayout = nil
        state.markdownSplitFraction = nil
        let v3 = ItemState(kind: .editor, version: 3, payload: try JSONEncoder().encode(state))
        let decoded = try #require(EditorItem.editorState(from: v3))
        let restored = EditorItem(session: mdItem.session)
        restored.restoreView(decoded)
        await restored.finishTextLoad()
        #expect(restored.mode == .text)
        #expect(restored.markdownLayout == .source)
        #expect(restored.markdownSplitFraction == MarkdownModeViewController.defaultSplitFraction)
    }

    @Test func markdownLayoutAndSplitFractionRestoreInVersionFour() async throws {
        defer { cleanUp() }
        let mdURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorModeStateTests-v4-\(UUID().uuidString).md")
        try Data("# Hi\n".utf8).write(to: mdURL)
        defer { try? FileManager.default.removeItem(at: mdURL) }
        let mdItem = try EditorItem(url: mdURL)
        mdItem.setMode(.text)
        await mdItem.finishTextLoad()
        mdItem.markdownLayout = .split
        mdItem.markdownSplitFraction = 0.65
        let payload = try #require(mdItem.restorableState)
        let decoded = try #require(EditorItem.editorState(from: payload))
        let restored = EditorItem(session: mdItem.session)
        restored.restoreView(decoded)
        await restored.finishTextLoad()
        #expect(restored.markdownLayout == .split)
        #expect(restored.markdownSplitFraction == 0.65)
    }

    @Test func anOutOfRangeSplitFractionIsClampedOnRestore() async throws {
        defer { cleanUp() }
        let mdURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorModeStateTests-clamp-\(UUID().uuidString).md")
        try Data("# Hi\n".utf8).write(to: mdURL)
        defer { try? FileManager.default.removeItem(at: mdURL) }
        let mdItem = try EditorItem(url: mdURL)
        mdItem.setMode(.text)
        await mdItem.finishTextLoad()
        let payload = try #require(mdItem.restorableState)
        var state = try #require(EditorItem.editorState(from: payload))
        for (saved, expected) in [
            (5.0, MarkdownModeViewController.clampedSplitFraction(1)),
            (-1.0, MarkdownModeViewController.clampedSplitFraction(0)),
        ] {
            state.markdownSplitFraction = saved
            let restored = EditorItem(session: mdItem.session)
            restored.restoreView(state)
            await restored.finishTextLoad()
            #expect(restored.markdownSplitFraction == expected)
            #expect(restored.markdownSplitFraction != saved)
        }
    }

    @Test func aSavedCaretStaysEmptyWhenHexUsesOverwrite() async throws {
        defer { cleanUp() }
        item.isInsertMode = false
        item.setMode(.text)
        await item.finishTextLoad()
        let caret = NSRange(location: 2, length: 0)
        let textView = try #require(item.textView)
        textView.setSelectedRange(caret)

        let tab = await restoredTab(try savedState())

        #expect(!tab.isInsertMode)
        #expect(tab.textView?.selectedRange == caret)
    }

    @Test func aVersionTwoStateComesBackInHex() async throws {
        defer { cleanUp() }
        var state = try savedState()
        state.mode = nil
        let version2 = ItemState(
            kind: .editor, version: 2, payload: try JSONEncoder().encode(state))
        let decoded = try #require(EditorItem.editorState(from: version2))
        let tab = await restoredTab(decoded)
        #expect(tab.mode == .hex)
    }

    @Test func anUnknownSavedModeComesBackInHex() async throws {
        defer { cleanUp() }
        var state = try savedState()
        state.mode = "preview"
        let tab = await restoredTab(state)
        #expect(tab.mode == .hex)
    }

    @Test func aSavedTextModeComesBackInViewerForAFileNowOverTheSizeLimit() async throws {
        defer { cleanUp() }
        var state = try savedState()
        state.mode = EditorMode.text.rawValue
        let growing = try FileHandle(forWritingTo: url)
        try growing.truncate(atOffset: TextModeLimits.fileByteCount + 1)
        try growing.close()
        let tab = try EditorItem(url: url)
        tab.restoreView(state)
        await tab.finishTextLoad()
        #expect(tab.mode == .text)
        #expect(tab.largeText != nil && tab.textView == nil)
    }

    @Test func aFutureVersionIsRefused() throws {
        defer { cleanUp() }
        let valid = try #require(item.restorableState)
        let future = ItemState(
            kind: .editor, version: EditorItem.stateVersion + 1, payload: valid.payload)
        #expect(EditorItem.editorState(from: future) == nil)
    }
}
