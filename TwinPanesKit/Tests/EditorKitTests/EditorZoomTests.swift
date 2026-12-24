import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

@Suite("EditorItem zoom")
@MainActor
struct EditorZoomTests {
    @Test("Editor tabs keep independent zoom levels across Hex and Editable Text")
    func independentPerTabZoom() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "EditorZoomTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileA = dir.appendingPathComponent("a.txt")
        let fileB = dir.appendingPathComponent("b.txt")
        try Data("alpha beta gamma\n".utf8).write(to: fileA)
        try Data("delta epsilon\n".utf8).write(to: fileB)

        let itemA = try EditorItem(url: fileA)
        let itemB = try EditorItem(url: fileB)
        itemA.openInDefaultMode()
        itemB.openInDefaultMode()
        await itemA.finishTextLoad()
        await itemB.finishTextLoad()

        let baseSize = CGFloat(EditorSettings.defaultFontSize)
        #expect(itemA.textEditor?.editorFont.pointSize == baseSize)
        #expect(itemB.textEditor?.editorFont.pointSize == baseSize)

        itemA.controller.zoomIn(nil)
        itemA.controller.zoomIn(nil)
        #expect(itemA.zoom == ViewerZoom(percent: 120))
        #expect(abs((itemA.textEditor?.editorFont.pointSize ?? 0) - baseSize * 1.2) < 0.01)
        #expect(abs(itemA.hexView.font.pointSize - baseSize * 1.2) < 0.01)
        #expect(itemB.zoom == .actualSize)
        #expect(itemB.textEditor?.editorFont.pointSize == baseSize)

        itemA.controller.resetZoom(nil)
        #expect(itemA.zoom == .actualSize)
        #expect(abs((itemA.textEditor?.editorFont.pointSize ?? 0) - baseSize) < 0.01)
    }

    @Test("Markdown Split layout zooms focused half independently and restores via EditorState")
    func markdownSplitZoomAndRestoration() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "EditorZoomMarkdownTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mdURL = dir.appendingPathComponent("doc.md")
        try Data("# Title\n\nParagraph text.\n".utf8).write(to: mdURL)

        let item = try EditorItem(url: mdURL)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = item.viewController
        item.openInDefaultMode()
        await item.finishTextLoad()
        item.setMarkdownLayout(.split)
        await item.finishMarkdownPreviewUpdates()

        // Source half focused -> zooms item.zoom only.
        if let textView = item.textView { window.makeFirstResponder(textView) }
        item.controller.zoomIn(nil)
        #expect(item.zoom == ViewerZoom(percent: 110))
        #expect(item.markdownPreviewZoom == .actualSize)

        // Preview half focused -> zooms item.markdownPreviewZoom only.
        if let preview = item.controller.markdownController?.previewView {
            window.makeFirstResponder(preview)
            item.controller.zoomIn(nil)
            item.controller.zoomIn(nil)
            #expect(item.markdownPreviewZoom == ViewerZoom(percent: 120))
            #expect(item.zoom == ViewerZoom(percent: 110))
            #expect(abs((preview.currentPageZoom ?? 0) - 1.2) < 0.001)
        }

        // Restoration round-trip preserves both zoom levels.
        let saved = try #require(item.restorableState)
        let decoded = try #require(EditorItem.editorState(from: saved))
        let restored = try EditorItem(url: mdURL)
        restored.restoreView(decoded)
        #expect(restored.zoom == ViewerZoom(percent: 110))
        #expect(restored.markdownPreviewZoom == ViewerZoom(percent: 120))

        item.willClose()
        restored.willClose()
    }
}
