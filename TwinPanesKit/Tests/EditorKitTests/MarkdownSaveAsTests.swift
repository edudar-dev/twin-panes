import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit

/// Save As can change a file between Markdown and non-Markdown while its tab stays open.
@MainActor
@Suite(.serialized) struct MarkdownSaveAsTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("MarkdownSaveAsTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func open(_ name: String) async throws -> EditorItem {
        let url = folder.appendingPathComponent(name)
        try Data("# Title\n\nBody text.\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.openInDefaultMode()
        await item.finishTextLoad()
        return item
    }

    @Test func savingPreviewedMarkdownAsPlainTextReturnsToEditableSource() async throws {
        defer { cleanUp() }
        let item = try await open("note.md")
        item.setMarkdownLayout(.preview)
        await item.finishMarkdownPreviewUpdates()
        #expect(!item.isTextEditable)

        try await item.saveAs(to: folder.appendingPathComponent("note.txt"))

        let ctrl = item.controller
        #expect(item.markdownLayout == .source)
        #expect(ctrl.markdownController?.layout == .source)
        #expect(ctrl.markdownLayoutControl.isHidden)
        #expect(!ctrl.encodingPopUp.isHidden)
        #expect(!ctrl.lineEndingPopUp.isHidden)
        #expect(item.isTextEditable)
        #expect(!item.isMarkdownHighlightingEnabled)
        #expect(!ctrl.commandScopes.contains(.item(.editor, part: "markdown")))
    }

    @Test func savingPlainTextAsMarkdownKeepsPreviewUnavailableWithoutAHost() async throws {
        defer { cleanUp() }
        let item = try await open("plain.txt")

        try await item.saveAs(to: folder.appendingPathComponent("plain.md"))

        let ctrl = item.controller
        #expect(!ctrl.markdownLayoutControl.isEnabled)
        #expect(ctrl.markdownLayoutControl.toolTip != nil)
        #expect(!item.canUseMarkdownPreview)
        item.setMarkdownLayout(.preview)
        #expect(item.markdownLayout == .source)
        #expect(item.isTextEditable)
        #expect(!ctrl.encodingPopUp.isHidden)
    }
}
