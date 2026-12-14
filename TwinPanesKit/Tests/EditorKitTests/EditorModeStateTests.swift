import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

/// The mode an editor tab comes back in after a relaunch (D69, docs/spec/editors.md#editor-item-and-mode-routing).
@MainActor
@Suite(.serialized) struct EditorModeStateTests {
    private final class RestorationWindow: NSWindow {
        var invalidations = 0

        override func invalidateRestorableState() {
            invalidations += 1
            super.invalidateRestorableState()
        }
    }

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

    @Test func theStateVersionIsThree() {
        #expect(EditorItem.stateVersion == 3)
    }

    @Test(arguments: [EditorMode.text, .hex, .markdown])
    func theSavedModeComesBack(mode: EditorMode) async throws {
        defer { cleanUp() }
        item.setMode(mode)
        await item.finishTextLoad()
        let tab = await restoredTab(try savedState())
        #expect(tab.mode == mode)
    }

    @Test func switchingTextModesInvalidatesSavedWindowState() async throws {
        defer { cleanUp() }
        let window = RestorationWindow(
            contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        window.invalidations = 0

        item.setMode(.markdown)

        #expect(window.invalidations > 0)
    }

    @Test(arguments: [EditorMode.text, .markdown])
    func aSavedCaretStaysEmptyWhenHexUsesOverwrite(mode: EditorMode) async throws {
        defer { cleanUp() }
        item.isInsertMode = false
        item.setMode(mode)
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
