import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Replace and Replace & Find in the text mode (docs/plans/M9a.md, D-k).
@MainActor
@Suite(.serialized) struct EditorTextReplaceTests {
    static let sample = "one fish\ntwo fish\nred fish"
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

    /// Runs `command` and waits for the searches it starts.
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

    @Test func replaceIsDisabledInTextWhileReadOnly() async throws {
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
        ] {
            let menuItem = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!item.controller.validateMenuItem(menuItem))
        }
    }

    @Test func replaceIsEnabledInText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let menuItem = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.editorReplace(_:)),
            keyEquivalent: "")
        #expect(item.controller.validateMenuItem(menuItem))
    }
}
