import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Replace, Replace & Find and Replace All in the text mode (D72, docs/spec/editors.md#in-file-find-and-replace).
@MainActor
@Suite(.serialized) struct EditorTextReplaceTests {
    static let sample = "one fish\ntwo fish\nred fish"
    /// Past `SpanRewrite.matchThreshold`, so Replace All rewrites a span.
    static let manyMatches = SpanRewrite.matchThreshold + 1
    static let invalidByte: UInt8 = 0xFF

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextReplaceTests-\(UUID().uuidString).txt")

    func makeItem(_ bytes: Data = Data(sample.utf8)) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        _ = item.controller.view
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    func fill(
        _ item: EditorItem, find: String, with replacement: String,
        options: TextSearch.Options = .init()
    ) {
        item.controller.findBar.field.stringValue = find
        item.controller.findBar.replaceField.stringValue = replacement
        item.controller.findBar.textOptions = options
    }

    /// Runs `command` and waits for the search and any rewrite it starts after it.
    func run(_ item: EditorItem, _ command: (HexEditorViewController) -> Void) async {
        let controller = item.controller
        command(controller)
        defer { controller.onSearchFinished = nil }
        while controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
        }
    }

    func bytes(_ item: EditorItem) throws -> Data { try item.read(0..<item.length) }

    func contents(_ item: EditorItem) throws -> String {
        String(decoding: try bytes(item), as: UTF8.self)
    }

    func status(_ item: EditorItem) -> String { item.controller.findBar.statusLabel.stringValue }

    @Test func replaceChangesTheSelectedMatchAsOneUndoableEdit() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "fish", with: "cat")
        item.textView?.setSelectedRange(NSRange(location: 4, length: 4))
        await run(item) { $0.editorReplace(nil) }
        #expect(try contents(item) == "one cat\ntwo fish\nred fish")
        item.undoInText()
        await item.finishTextLoad()
        #expect(try contents(item) == Self.sample)
    }

    @Test func replaceWithoutAMatchingSelectionFindsFirst() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "fish", with: "cat")
        await run(item) { $0.editorReplace(nil) }
        #expect(try contents(item) == Self.sample)
        #expect(item.textView?.selectedRange() == NSRange(location: 4, length: 4))
    }

    @Test func replaceAndFindMovesToTheNextMatch() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "fish", with: "cat")
        item.textView?.setSelectedRange(NSRange(location: 4, length: 4))
        await run(item) { $0.editorReplaceAndFind(nil) }
        #expect(try contents(item) == "one cat\ntwo fish\nred fish")
        #expect(item.textView?.selectedRange() == NSRange(location: 12, length: 4))
    }

    @Test func replaceTakesARegexTemplate() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "(t)wo", with: "$1hree", options: .init(isRegularExpression: true))
        item.textView?.setSelectedRange(NSRange(location: 9, length: 3))
        await run(item) { $0.editorReplace(nil) }
        #expect(try contents(item) == "one fish\nthree fish\nred fish")
    }

    @Test func replaceAtTheEndAddsNoFinalLineEnding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "red fish", with: "end")
        item.textView?.setSelectedRange(NSRange(location: 18, length: 8))
        await run(item) { $0.editorReplace(nil) }
        #expect(try contents(item) == "one fish\ntwo fish\nend")
    }

    @Test func replaceAllWaitsForMarkedTextToBeCommitted() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let original = "aa"
        let item = try await makeItem(Data(original.utf8))
        let view = try #require(item.textView)
        fill(item, find: "a", with: "b")
        let command = NSMenuItem(
            title: "Replace All", action: #selector(HexEditorViewController.editorReplaceAll(_:)),
            keyEquivalent: "")
        view.setMarkedText(
            "a", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: original.utf16.count, length: 0))
        try #require(view.hasMarkedText())
        try #require(!item.controller.validateMenuItem(command))
        item.controller.editorReplaceAll(nil)
        #expect(!item.controller.isSearching)
        #expect(try contents(item) == original)
        #expect(view.hasMarkedText())
        view.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(item.controller.validateMenuItem(command))
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try contents(item) == "bbb\n")
    }

    @Test func replaceAllChangesEveryMatchInOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "fish", with: "cat")
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try contents(item) == "one cat\ntwo cat\nred cat")
        #expect(status(item) == "Replaced 3 matches")
        item.undoInText()
        await item.finishTextLoad()
        #expect(try contents(item) == Self.sample)
        #expect(!item.canUndo)
    }

    @Test func replaceAllTakesRegexGroups() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "(\\w+) fish", with: "fish $1", options: .init(isRegularExpression: true))
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try contents(item) == "fish one\nfish two\nfish red")
    }

    @Test func replaceAllWithARegexThatMatchesEmptyTextReplacesEachPositionOnce() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "^", with: "> ", options: .init(isRegularExpression: true))
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try contents(item) == "> one fish\n> two fish\n> red fish")
    }

    @Test func replaceAllAboveTheThresholdIsOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let original = String(repeating: "ab\n", count: Self.manyMatches)
        let item = try await makeItem(Data(original.utf8))
        fill(item, find: "a", with: "xyz")
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try contents(item) == String(repeating: "xyzb\n", count: Self.manyMatches))
        item.undoInText()
        await item.finishTextLoad()
        #expect(try contents(item) == original)
        #expect(!item.canUndo)
    }

    @Test func replaceAllDropsFindAllsHighlights() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        fill(item, find: "fish", with: "cat")
        await run(item) { $0.findAll() }
        #expect(item.textHighlightCount == 3)
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(item.textHighlightCount == 0)
    }

    @Test func replaceAllRefusesAReplacementTheEncodingCantHold() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try #require("caf\u{E9} caf\u{E9}".data(using: .windowsCP1252))
        let item = try await makeItem(original)
        fill(item, find: "caf", with: "\u{1F600}")
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try bytes(item) == original)
        #expect(!item.canUndo)
        #expect(status(item).contains("Can't type"))
    }

    @Test func replaceRefusesAReplacementTheEncodingCantHold() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try #require("caf\u{E9} caf\u{E9}".data(using: .windowsCP1252))
        let item = try await makeItem(original)
        fill(item, find: "caf", with: "\u{1F600}")
        item.textView?.setSelectedRange(NSRange(location: 0, length: 3))
        await run(item) { $0.editorReplace(nil) }
        #expect(try bytes(item) == original)
        #expect(!item.canUndo)
    }

    @Test func aMatchHoldingInvalidBytesIsRefusedByReplaceAll() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        var original = Data("caf\u{E9} ok \u{E9}t\u{E9} ".utf8)
        original.append(Self.invalidByte)
        original.append(contentsOf: "x\n".utf8)
        let item = try await makeItem(original)
        fill(item, find: "ok.*", with: "-", options: .init(isRegularExpression: true))
        await run(item) { $0.editorReplaceAll(nil) }
        #expect(try bytes(item) == original)
        #expect(status(item) == TextReplaceFailure.invalidBytesMessage)
    }

    @Test func aMatchHoldingInvalidBytesIsRefusedByReplace() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        var original = Data("caf\u{E9} ok \u{E9}t\u{E9} ".utf8)
        original.append(Self.invalidByte)
        original.append(contentsOf: "x\n".utf8)
        let item = try await makeItem(original)
        fill(item, find: "\u{FFFD}x", with: "-")
        let start = (item.textView?.string as NSString?)?.range(of: "\u{FFFD}x")
        item.textView?.setSelectedRange(try #require(start))
        await run(item) { $0.editorReplace(nil) }
        #expect(try bytes(item) == original)
        #expect(status(item) == TextReplaceFailure.invalidBytesMessage)
    }

    @Test func replaceAndReplaceAllAreDisabledWhileReadOnly() async throws {
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        try Data(Self.sample.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let item = try EditorItem(url: url)
        _ = item.controller.view
        item.setMode(.text)
        await item.finishTextLoad()
        for action in [
            #selector(HexEditorViewController.editorReplace(_:)),
            #selector(HexEditorViewController.editorReplaceAndFind(_:)),
            #selector(HexEditorViewController.editorReplaceAll(_:)),
        ] {
            let menuItem = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!item.controller.validateMenuItem(menuItem))
        }
    }

    @Test func replaceIsEnabledInText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let menuItem = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.editorReplaceAll(_:)),
            keyEquivalent: "")
        #expect(item.controller.validateMenuItem(menuItem))
    }
}
