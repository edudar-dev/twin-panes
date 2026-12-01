import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

@MainActor
private final class StatusSpy: WorkspaceHost {
    var messages: [String] = []
    func showStatus(_ message: String) { messages.append(message) }
}

/// Replace and Replace & Find in hex (docs/plans/M9a.md, D-k).
@MainActor
@Suite(.serialized) struct HexEditorReplaceTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("HexEditorReplaceTests-\(UUID().uuidString).bin")

    /// An insert-mode tab on `text`, finding "ab" as UTF-8 and replacing it with
    /// `replacement`.
    func makeItem(_ text: String = "ab..ab", replacement: String) throws -> HexEditorItem {
        try Data(text.utf8).write(to: url)
        let item = try HexEditorItem(url: url)
        let controller = item.controller
        _ = controller.view
        controller.findBar.kind = .utf8
        controller.findBar.field.stringValue = "ab"
        controller.findBar.replaceField.stringValue = replacement
        return item
    }

    func contents(_ item: HexEditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    func waitForSearch(_ controller: HexEditorViewController) async {
        guard controller.isSearching else { return }
        let finished = AsyncSignal()
        controller.onSearchFinished = { finished.signal() }
        defer { controller.onSearchFinished = nil }
        await finished.wait()
    }

    @Test func showReplaceShowsTheBarWithItsReplaceRow() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = try makeItem(replacement: "").controller
        controller.editorShowReplace(nil)
        #expect(!controller.findBar.isHidden && controller.findBar.showsReplace)
    }

    @Test func replaceReplacesASelectedMatchAndSelectsTheReplacement() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        item.hexView.select(0..<2)
        item.controller.editorReplace(nil)
        #expect(try contents(item) == "XYZ..ab")
        #expect(item.hexView.selection.range == 0..<3)
    }

    @Test func replaceReadsHexAsTheFindKindSays() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "")
        item.controller.findBar.kind = .hex
        item.controller.findBar.field.stringValue = "61 62"
        item.controller.findBar.replaceField.stringValue = "41"
        item.hexView.select(4..<6)
        item.controller.editorReplace(nil)
        #expect(try contents(item) == "ab..A")
    }

    @Test func replaceWithoutASelectedMatchFindsInstead() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        item.hexView.select(1..<3)
        item.controller.editorReplace(nil)
        await waitForSearch(item.controller)
        #expect(try contents(item) == "ab..ab")
        #expect(item.hexView.selection.range == 4..<6)
    }

    @Test func replaceAndFindSelectsTheNextMatchAfterTheReplacement() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem("ab.ab", replacement: "abab")
        item.hexView.select(0..<2)
        item.controller.editorReplaceAndFind(nil)
        await waitForSearch(item.controller)
        #expect(try contents(item) == "abab.ab")
        #expect(item.hexView.selection.range == 5..<7)
    }

    @Test func replaceDropsFindAllHighlights() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "")
        item.controller.findAll()
        await waitForSearch(item.controller)
        item.controller.editorReplace(nil)
        #expect(try contents(item) == "..ab")
        #expect(item.hexView.highlights.isEmpty)
    }

    @Test func overwriteModeReplaceWarnsThatTheLengthChanged() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        let host = StatusSpy()
        item.host = host
        item.isInsertMode = false
        item.hexView.select(0..<2)
        item.controller.editorReplace(nil)
        #expect(try contents(item) == "XYZ..ab")
        #expect(item.controller.findBar.statusLabel.stringValue.contains("length"))
        #expect(host.messages.last?.contains("length") == true)
    }

    @Test func overwriteModeReplaceAndFindKeepsTheWarningWithTheFindResult() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        item.isInsertMode = false
        item.hexView.select(0..<2)
        item.controller.editorReplaceAndFind(nil)
        await waitForSearch(item.controller)
        let status = item.controller.findBar.statusLabel.stringValue
        #expect(status.contains("length") && status.contains("Found at 0x5"))
    }

    @Test func replaceIsDisabledWhileReadOnly() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("ab".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let controller = try HexEditorItem(url: url).controller
        _ = controller.view
        controller.editorShowReplace(nil)
        let menuItem = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.editorReplace(_:)),
            keyEquivalent: "")
        #expect(!controller.validateMenuItem(menuItem))
        #expect(!controller.findBar.canReplace)
    }
}
