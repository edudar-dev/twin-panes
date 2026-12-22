import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

@MainActor
@Suite struct EditorPreferencesIntegrationTests {
    private func makeTempFile(named name: String, data: Data) throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "EditorPreferencesIntegration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return (url, dir)
    }

    @Test func liveFontColorAndThresholdUpdatesPreserveEditsAndUndoHistory() async throws {
        let (url, dir) = try makeTempFile(named: "notes.txt", data: Data("hello world\n".utf8))
        defer { try? FileManager.default.removeItem(at: dir) }

        let editorPrefs = EditorPreferences()
        let item = try EditorItem(url: url, editorPreferences: editorPrefs)
        defer { item.willClose() }

        item.openInDefaultMode()
        await item.finishTextLoad()
        #expect(item.mode == .text)
        let textView = try #require(item.textView)

        // Make an edit in Text mode so the session is dirty with undo history.
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        textView.insertText("goodbye", replacementRange: NSRange(location: 0, length: 5))
        #expect(item.isDirty)
        #expect(item.canUndo)
        #expect(textView.string == "goodbye world\n")

        // Change font, colors, and lower threshold live via EditorPreferences.
        editorPrefs.settings = EditorSettings(
            fontName: "Menlo",
            fontSize: 16,
            editableTextLimitMiB: 1,
            colors: EditorColorOverrides(
                text: EditorRGBColor(hex: 0x224466),
                background: EditorRGBColor(hex: 0xF8F8F2),
                gutterText: EditorRGBColor(hex: 0x778899),
                modifiedBytes: EditorRGBColor(hex: 0xDD6600),
                findHighlight: EditorRGBColor(hex: 0x222266)))

        #expect(item.hexView.font.pointSize == 16)
        #expect(
            textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                == item.hexView.font)
        #expect(item.isDirty)
        #expect(item.canUndo)
        #expect(textView.string == "goodbye world\n")

        // Undo must still work after preference changes.
        item.undoInText()
        await item.finishTextLoad()
        #expect(textView.string == "hello world\n")
        #expect(!item.isDirty)
    }

    @Test func configuredEditableTextLimitRoutesLargerFilesToReadOnlyViewer() async throws {
        // 1.5 MiB text file: editable under default 16 MiB, read-only under 1 MiB limit.
        let line = String(repeating: "a", count: 63) + "\n"
        let repeated = String(repeating: line, count: 24 * 1024)
        let (url, dir) = try makeTempFile(named: "medium.txt", data: Data(repeated.utf8))
        defer { try? FileManager.default.removeItem(at: dir) }

        let editorPrefs = EditorPreferences(initial: EditorSettings(editableTextLimitMiB: 1))
        let item = try EditorItem(url: url, editorPreferences: editorPrefs)
        defer { item.willClose() }

        item.openInDefaultMode()
        await item.finishTextLoad()
        #expect(item.mode == .text)
        #expect(item.largeText != nil)
        #expect(item.largeText?.editableTextByteLimit == 1 * EditorSettings.bytesPerMiB)

        // Raising the threshold keeps the open read-only banner accurate until mode switch.
        editorPrefs.settings.editableTextLimitMiB = 4
        #expect(item.largeText?.editableTextByteLimit == 1 * EditorSettings.bytesPerMiB)

        // Switching Hex -> Text re-evaluates using the new 4 MiB threshold.
        item.setMode(.hex)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText == nil)
        #expect(item.textView != nil)

        // Lowering the threshold below an already-open editable file must not eject it on Undo/Redo.
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 0, length: 1))
        textView.insertText("Z", replacementRange: NSRange(location: 0, length: 1))
        #expect(item.isDirty)
        #expect(item.canUndo)

        editorPrefs.settings.editableTextLimitMiB = 1
        item.undoInText()
        await item.finishTextLoad()
        #expect(item.largeText == nil)
        #expect(item.textView != nil)
        #expect(!item.isDirty)

        item.redoInText()
        await item.finishTextLoad()
        #expect(item.largeText == nil)
        #expect(item.textView != nil)
        #expect(item.isDirty)
    }

    @Test func liveThemeSwitchUpdatesHexTextAndMarkdownPreservingState() async throws {
        let (url, dir) = try makeTempFile(named: "readme.md", data: Data("# Title\n\nBody\n".utf8))
        defer { try? FileManager.default.removeItem(at: dir) }

        let editorPrefs = EditorPreferences()
        let item = try EditorItem(url: url, editorPreferences: editorPrefs)
        defer { item.willClose() }

        item.openInDefaultMode()
        await item.finishTextLoad()
        let textView = try #require(item.textView)

        textView.setSelectedRange(NSRange(location: 0, length: 7))
        textView.insertText("# Edited", replacementRange: NSRange(location: 0, length: 7))
        #expect(item.isDirty)
        #expect(item.canUndo)

        editorPrefs.settings.theme = .solarized
        #expect(item.hexView.colors.theme == .solarized)
        #expect(item.controller.markdownController?.theme == .solarized)
        #expect(item.isDirty)
        #expect(item.canUndo)
        #expect(textView.string == "# Edited\n\nBody\n")

        let html = MarkdownHTML.fullPageHTML(bodyHTML: "<p>hi</p>", theme: .solarized)
        #expect(html.contains("data-tp-theme=\"solarized\""))
        let systemHTML = MarkdownHTML.fullPageHTML(bodyHTML: "<p>hi</p>", theme: .system)
        #expect(!systemHTML.contains("data-tp-theme"))
    }
}
