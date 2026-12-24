import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

@Suite("Viewer zoom surfaces")
@MainActor
struct ViewerZoomSurfaceTests {
    @Test("StructuredVirtualTextAdapter scales VirtualTextView font with zoom")
    func structuredTextZoom() {
        let adapter = StructuredVirtualTextAdapter()
        let baseSize = adapter.textView.font.pointSize
        #expect(baseSize == CGFloat(EditorSettings.defaultFontSize))

        adapter.zoom = ViewerZoom(percent: 130)
        #expect(abs(adapter.textView.font.pointSize - baseSize * 1.3) < 0.01)

        adapter.zoom = .actualSize
        #expect(abs(adapter.textView.font.pointSize - baseSize) < 0.01)
    }

    @Test("MarkdownPreviewView applies zoom to WKWebView pageZoom")
    func markdownPreviewZoom() async {
        let folder = FileManager.default.temporaryDirectory
        let preview = MarkdownPreviewView(parentFolder: folder)
        preview.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        preview.zoom = ViewerZoom(percent: 140)
        preview.update(source: "# Heading\n\nBody text.", immediate: true)
        await preview.finishUpdates()

        #expect(abs((preview.currentPageZoom ?? 0) - 1.4) < 0.001)

        preview.zoom = ViewerZoom(percent: 80)
        #expect(abs((preview.currentPageZoom ?? 0) - 0.8) < 0.001)

        preview.zoom = .actualSize
        #expect(abs((preview.currentPageZoom ?? 0) - 1.0) < 0.001)
        preview.tearDown()
    }

    @Test("MarkdownModeViewController forwards previewZoom and tracks preview focus")
    func markdownModeZoomAndFocus() async {
        let textController = TextModeViewController()
        let md = MarkdownModeViewController(
            textController: textController, parentFolder: FileManager.default.temporaryDirectory)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = md
        md.view.layoutSubtreeIfNeeded()

        #expect(!md.isPreviewFocused)

        md.previewZoom = ViewerZoom(percent: 120)
        md.setLayout(.preview)
        await md.finishPreviewUpdates()
        #expect(md.isPreviewFocused)
        #expect(abs((md.previewView?.currentPageZoom ?? 0) - 1.2) < 0.001)

        md.setLayout(.split)
        md.view.layoutSubtreeIfNeeded()
        window.makeFirstResponder(textController.textView)
        #expect(!md.isPreviewFocused)

        if let preview = md.previewView {
            window.makeFirstResponder(preview)
            #expect(md.isPreviewFocused)
        }
        md.tearDownPreview()
    }
}
