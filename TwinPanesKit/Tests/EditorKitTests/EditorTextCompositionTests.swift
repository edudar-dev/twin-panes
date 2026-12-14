import AppKit
import Foundation
import Testing
import WorkspaceKit

@testable import EditorKit

/// An input method's composition reaches the session once, as one undo step, and never
/// stays open across a mode switch or Go to Line (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextCompositionTests {
    private static let noReplacement = NSRange(location: NSNotFound, length: 0)
    private static let fileBytes = Data("abc\n".utf8)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextCompositionTests-\(UUID().uuidString).txt")

    private func makeItem() throws -> EditorItem {
        try Self.fileBytes.write(to: url)
        return try EditorItem(url: url)
    }

    private func showText(_ item: EditorItem) async throws -> NSTextView {
        item.setMode(.text)
        await item.finishTextLoad()
        return try #require(item.textView)
    }

    private func compose(_ text: String, at unit: Int, in textView: NSTextView) {
        textView.setSelectedRange(NSRange(location: unit, length: 0))
        textView.setMarkedText(
            text, selectedRange: NSRange(location: 1, length: 0),
            replacementRange: Self.noReplacement)
    }

    private func fileText(_ item: EditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    @Test func aCommittedCompositionIsOneUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try await showText(item)
        compose("n", at: 1, in: textView)
        compose("你", at: 1, in: textView)
        #expect(try fileText(item) == "abc\n")
        textView.insertText("你", replacementRange: Self.noReplacement)
        #expect(try fileText(item) == "a你bc\n")
        #expect(item.isDirty)
        _ = item.undo()
        #expect(try fileText(item) == "abc\n")
        #expect(!item.canUndo)
    }

    @Test(arguments: [EditorMode.text, .markdown])
    func savingWindowStateDuringCompositionKeepsBytesUncommitted(mode: EditorMode) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.setMode(mode)
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        compose("你", at: Self.fileBytes.count, in: textView)
        try #require(textView.hasMarkedText())

        #expect(item.restorableState != nil)
        #expect(textView.hasMarkedText())
        #expect(try item.read(0..<item.length) == Self.fileBytes)
        #expect(!item.isDirty)
    }

    @Test func aCancelledCompositionLeavesTheTabClean() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try await showText(item)
        compose("k", at: 1, in: textView)
        textView.setMarkedText(
            "", selectedRange: NSRange(location: 0, length: 0),
            replacementRange: Self.noReplacement)
        textView.unmarkText()
        #expect(try fileText(item) == "abc\n")
        #expect(!item.isDirty)
    }

    @Test func switchingToHexMidCompositionCommitsIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try await showText(item)
        compose("你", at: 1, in: textView)
        item.setMode(.hex)
        #expect(try fileText(item) == "a你bc\n")
        #expect(!textView.hasMarkedText())
        #expect(item.hexView.layout.length == item.length)
    }

    @Test func goingToALineMidCompositionCommitsItFirst() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try await showText(item)
        compose("你", at: 1, in: textView)
        item.goToLine(typing: "1")
        #expect(try fileText(item) == "a你bc\n")
        #expect(!textView.hasMarkedText())
    }
}
