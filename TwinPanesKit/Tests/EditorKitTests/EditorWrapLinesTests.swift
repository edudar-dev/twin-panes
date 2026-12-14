import AppKit
import Foundation
import Testing
import WorkspaceKit

@testable import EditorKit

/// Text > Wrap Lines per editor tab (D71, D73, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorWrapLinesTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorWrapLinesTests-\(UUID().uuidString).txt")
    let item: EditorItem

    init() throws {
        try Data("hello\n".utf8).write(to: url)
        item = try EditorItem(url: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: url) }
    private func showText(_ item: EditorItem) async {
        item.setMode(.text)
        await item.finishTextLoad()
    }

    private func menuItem() -> NSMenuItem {
        NSMenuItem(
            title: "Wrap Lines", action: #selector(HexEditorViewController.toggleWrapLines(_:)),
            keyEquivalent: "")
    }

    private func savedState(of item: EditorItem) throws -> EditorState {
        let state = try #require(item.restorableState)
        return try #require(EditorItem.editorState(from: state))
    }

    @Test func theCommandTogglesTheTabAndItsTextView() async throws {
        defer { cleanUp() }
        await showText(item)
        #expect(item.wrapsLines)
        item.controller.toggleWrapLines(nil)
        #expect(!item.wrapsLines)
        #expect(item.controller.textController?.wrapsLines == false)
        item.controller.toggleWrapLines(nil)
        #expect(item.wrapsLines)
        #expect(item.controller.textController?.wrapsLines == true)
    }

    @Test func aTextViewBuiltAfterUnwrappingStartsUnwrapped() async {
        defer { cleanUp() }
        item.wrapsLines = false
        await showText(item)
        #expect(item.controller.textController?.wrapsLines == false)
    }

    @Test func theCommandIsDisabledInHexAndEnabledInText() async {
        defer { cleanUp() }
        let command = menuItem()
        #expect(!item.controller.validateMenuItem(command))
        await showText(item)
        #expect(item.controller.validateMenuItem(command))
    }

    @Test func theCheckmarkFollowsTheState() async {
        defer { cleanUp() }
        await showText(item)
        let command = menuItem()
        _ = item.controller.validateMenuItem(command)
        #expect(command.state == .on)
        item.wrapsLines = false
        _ = item.controller.validateMenuItem(command)
        #expect(command.state == .off)
    }

    @Test func eachTabKeepsItsOwnState() async throws {
        defer { cleanUp() }
        let other = try EditorItem(url: url)
        await showText(item)
        await showText(other)
        item.wrapsLines = false
        #expect(other.wrapsLines)
        #expect(item.controller.textController?.wrapsLines == false)
    }

    @Test func theSavedStateBringsBackUnwrapped() throws {
        defer { cleanUp() }
        item.wrapsLines = false
        let tab = EditorItem(session: item.session)
        tab.restoreView(try savedState(of: item))
        #expect(!tab.wrapsLines)
    }

    @Test func aStateWithoutTheFieldComesBackWrapped() throws {
        defer { cleanUp() }
        var state = try savedState(of: item)
        state.wrapsLines = nil
        let tab = EditorItem(session: item.session)
        tab.wrapsLines = false
        tab.restoreView(state)
        #expect(tab.wrapsLines)
    }
}
