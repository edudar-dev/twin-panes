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

/// Replace, Replace & Find and Replace All in hex (D72, docs/spec/editors.md#in-file-find-and-replace).
@MainActor
@Suite(.serialized) struct HexEditorReplaceTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("HexEditorReplaceTests-\(UUID().uuidString).bin")

    /// An insert-mode tab on `text`, finding "ab" as UTF-8 and replacing it with
    /// `replacement`.
    func makeItem(_ text: String = "ab..ab", replacement: String) throws -> EditorItem {
        try Data(text.utf8).write(to: url)
        let item = try EditorItem(url: url)
        let controller = item.controller
        _ = controller.view
        controller.findBar.kind = .utf8
        controller.findBar.field.stringValue = "ab"
        controller.findBar.replaceField.stringValue = replacement
        return item
    }

    func contents(_ item: EditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    func waitForSearch(_ controller: HexEditorViewController) async {
        guard controller.isSearching else { return }
        let finished = AsyncSignal()
        controller.onSearchFinished = { finished.signal() }
        defer { controller.onSearchFinished = nil }
        await finished.wait()
    }

    /// Waits through Replace All's passes: a count, then a rewrite above the threshold.
    func waitForReplaceAll(_ controller: HexEditorViewController) async {
        while controller.isSearching { await waitForSearch(controller) }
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
        let controller = try EditorItem(url: url).controller
        _ = controller.view
        controller.editorShowReplace(nil)
        for action in [
            #selector(HexEditorViewController.editorReplace(_:)),
            #selector(HexEditorViewController.editorReplaceAll(_:)),
        ] {
            let menuItem = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!controller.validateMenuItem(menuItem))
        }
        #expect(!controller.findBar.canReplace)
    }

    @Test func replaceAllBelowTheThresholdIsOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        item.controller.editorReplaceAll(nil)
        await waitForReplaceAll(item.controller)
        #expect(try contents(item) == "XYZ..XYZ")
        #expect(item.session.undoStack.undoCount == 1)
        #expect(item.controller.findBar.statusLabel.stringValue.contains("Replaced 2 matches"))
    }

    @Test func replaceAllAboveTheThresholdRewritesTheSpanAsOnePiece() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let count = SpanRewrite.matchThreshold + 1
        let text = "." + String(repeating: "ab.", count: count)
        let item = try makeItem(text, replacement: "X")
        item.controller.editorReplaceAll(nil)
        await waitForReplaceAll(item.controller)
        #expect(try contents(item) == "." + String(repeating: "X.", count: count))
        // The byte before the first match, the rewritten span, the byte after the last.
        #expect(item.buffer.tree.pieceCount == 3)
        #expect(item.session.undoStack.undoCount == 1)
        let status = item.controller.findBar.statusLabel.stringValue
        #expect(status.contains("Replaced \(count.formatted()) matches"))
        item.controller.undo(nil)
        #expect(try contents(item) == text)
    }

    /// Starts Replace All above the threshold and calls `act` once its count is done and
    /// the rewrite has started, before the rewrite can finish; returns when it has.
    func duringTheRewrite(
        of item: EditorItem, _ act: @escaping @MainActor () -> Void
    ) async {
        let controller = item.controller
        let finished = AsyncSignal()
        var stages = 0
        controller.onSearchFinished = {
            stages += 1
            if stages == 1 { act() } else { finished.signal() }
        }
        defer { controller.onSearchFinished = nil }
        controller.editorReplaceAll(nil)
        await finished.wait()
    }

    @Test func escapeStopsTheRewrite() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let text = String(repeating: "ab.", count: SpanRewrite.matchThreshold + 1)
        let item = try makeItem(text, replacement: "X")
        await duringTheRewrite(of: item) { item.controller.editorCloseFind(nil) }
        #expect(try contents(item) == text && item.session.undoStack.undoCount == 0)
        #expect(!item.controller.isSearching)
        #expect(item.controller.findBar.statusLabel.stringValue == "Cancelled")
    }

    @Test func anEditDuringTheRewriteDropsItsResult() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let text = String(repeating: "ab.", count: SpanRewrite.matchThreshold + 1)
        let item = try makeItem(text, replacement: "X")
        let host = StatusSpy()
        item.host = host
        await duringTheRewrite(of: item) {
            item.hexView.go(to: 2)
            item.hexView.insertText("FF")
        }
        #expect(item.length == UInt64(text.utf8.count + 1))
        #expect(try !contents(item).contains("X"))
        #expect(item.session.undoStack.undoCount == 1)
        let stopped = "The file was edited; Replace All stopped"
        #expect(item.controller.findBar.statusLabel.stringValue == stopped)
        #expect(host.messages.last == stopped)
    }

    @Test func replaceAllStopsWhenTheFileIsEditedWhileItCounts() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        let gated = GatedBytes(wrapping: item.snapshot)
        item.controller.searchSourceOverride = gated
        item.controller.editorReplaceAll(nil)
        await gated.waitUntilStarted()
        item.hexView.go(to: 2)
        item.hexView.insertText("FF")
        gated.release()
        await waitForReplaceAll(item.controller)
        #expect(try contents(item).hasSuffix("..ab") && item.session.undoStack.undoCount == 1)
        let status = item.controller.findBar.statusLabel.stringValue
        #expect(status == "The file was edited; Replace All stopped")
    }

    @Test func escapeStopsReplaceAll() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        let gated = GatedBytes(wrapping: item.snapshot)
        item.controller.searchSourceOverride = gated
        item.controller.editorReplaceAll(nil)
        await gated.waitUntilStarted()
        item.controller.editorCloseFind(nil)
        gated.release()
        await gated.waitUntilFinished()
        #expect(try contents(item) == "ab..ab" && !item.controller.isSearching)
        #expect(item.controller.findBar.statusLabel.stringValue == "Cancelled")
    }

    @Test func overwriteModeReplaceAllWarnsThatTheLengthChanged() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(replacement: "XYZ")
        item.isInsertMode = false
        item.controller.editorReplaceAll(nil)
        await waitForReplaceAll(item.controller)
        #expect(item.controller.findBar.statusLabel.stringValue.contains("length"))
    }

    @Test func replaceAllWithoutMatchesChangesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem("....", replacement: "XYZ")
        item.controller.editorReplaceAll(nil)
        await waitForReplaceAll(item.controller)
        #expect(item.session.undoStack.undoCount == 0)
        #expect(item.controller.findBar.statusLabel.stringValue == "Not found")
    }
}
