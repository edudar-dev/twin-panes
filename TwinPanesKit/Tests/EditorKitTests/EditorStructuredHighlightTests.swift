import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

@MainActor
@Suite(.serialized) struct EditorStructuredHighlightTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorStructuredHighlightTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func openInText(_ name: String, _ bytes: Data) async throws -> EditorItem {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    @Test(arguments: [
        ("config.json", StructuredFormat.json),
        ("config.yaml", StructuredFormat.yaml),
        ("config.yml", StructuredFormat.yaml),
        ("config.toml", StructuredFormat.toml),
        ("config.xml", StructuredFormat.xml),
        ("config.plist", StructuredFormat.plist),
        ("table.csv", StructuredFormat.csv),
        ("table.tsv", StructuredFormat.tsv),
        ("app.properties", StructuredFormat.properties),
    ])
    func structuredFormatsEnableTextModeHighlighting(
        name: String, expected: StructuredFormat
    ) async throws {
        defer { cleanUp() }
        let item = try await openInText(name, Data("a = 1\n".utf8))
        #expect(item.syntaxHighlightMode == .structured(expected))
        #expect(item.controller.textController?.syntaxHighlightMode == .structured(expected))
    }

    @Test func plainTextStaysUncolored() async throws {
        defer { cleanUp() }
        let item = try await openInText("notes.txt", Data("plain text\n".utf8))
        #expect(item.syntaxHighlightMode == nil)
        #expect(item.controller.textController?.syntaxHighlightMode == nil)
    }

    @Test func structuredFileOverThreeMiBStaysUncoloredInEditableText() async throws {
        defer { cleanUp() }
        let row = String(repeating: "a", count: 1023) + "\n"
        let count = Int(EditorMode.syntaxHighlightByteLimit) / 1024
        var content = String(repeating: row, count: count)
        content.append("x")  // 3 MiB + 1 byte, still well below 16 MiB text cap
        let item = try await openInText("big.yaml", Data(content.utf8))
        #expect(item.mode == .text)
        #expect(item.largeText == nil)
        #expect(item.length > EditorMode.syntaxHighlightByteLimit)
        #expect(item.syntaxHighlightMode == nil)
        #expect(item.controller.textController?.syntaxHighlightMode == nil)
    }

    @Test func editingStructuredFilePastThreeMiBDisablesAndUndoRestoresHighlighting() async throws {
        defer { cleanUp() }
        let row = String(repeating: "a", count: 1023) + "\n"
        let count = Int(EditorMode.syntaxHighlightByteLimit) / 1024
        let content = String(repeating: row, count: count)
        let item = try await openInText("limit.yaml", Data(content.utf8))
        #expect(item.syntaxHighlightMode == .structured(.yaml))
        #expect(item.controller.textController?.syntaxHighlightMode == .structured(.yaml))

        let view = try #require(item.textView)
        view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        #expect(item.length > EditorMode.syntaxHighlightByteLimit)
        #expect(item.syntaxHighlightMode == nil)
        #expect(item.controller.textController?.syntaxHighlightMode == nil)

        item.undoInText()
        #expect(item.length <= EditorMode.syntaxHighlightByteLimit)
        #expect(item.syntaxHighlightMode == .structured(.yaml))
        #expect(item.controller.textController?.syntaxHighlightMode == .structured(.yaml))
    }

    @Test func saveAsUpdatesStructuredHighlightingMode() async throws {
        defer { cleanUp() }
        let item = try await openInText("data.txt", Data("{\"k\": 1}\n".utf8))
        #expect(item.syntaxHighlightMode == nil)

        try await item.saveAs(to: folder.appendingPathComponent("data.json"))
        #expect(item.syntaxHighlightMode == .structured(.json))
        #expect(item.controller.textController?.syntaxHighlightMode == .structured(.json))

        try await item.saveAs(to: folder.appendingPathComponent("data.plain.txt"))
        #expect(item.syntaxHighlightMode == nil)
        #expect(item.controller.textController?.syntaxHighlightMode == nil)
    }
}
