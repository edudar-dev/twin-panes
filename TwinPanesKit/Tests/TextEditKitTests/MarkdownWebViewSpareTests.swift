import AppKit
import Testing
import WebKit

@testable import TextEditKit

/// The web view readied ahead of a tab's first preview.
@MainActor
struct MarkdownWebViewSpareTests {
    private let folder = FileManager.default.temporaryDirectory

    @Test func previewAdoptsThePreparedWebViewAndLeavesAnotherBehind() async throws {
        let spare = MarkdownWebViewSpare()
        spare.prepare()
        let prepared = try #require(spare.spare?.webView)
        let view = MarkdownPreviewView(parentFolder: folder, spare: spare)

        // Taken before its own blank page has loaded: that load must not stand in for ours.
        view.update(source: "needle", immediate: true)
        await view.waitForPageLoad()

        #expect(webViews(in: view) == [prepared])
        #expect(await text(of: view).contains("needle"))
        #expect(spare.isReady && spare.spare?.webView !== prepared)
        view.tearDown()
    }

    @Test func adoptedWebViewLoadsImagesWithThePreviewsOwnAccess() async throws {
        let images = folder.appendingPathComponent("spare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: images) }
        let pixel = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:]))
        try pixel.write(to: images.appendingPathComponent("dot.png"))
        let spare = MarkdownWebViewSpare()
        spare.prepare()
        let view = MarkdownPreviewView(
            parentFolder: images, spare: spare, grantAccess: { _ in (true, nil) })

        view.update(source: "![dot](dot.png)", immediate: true)
        await view.waitForPageLoad()

        let width = await view.evaluatePreviewScript(
            "const i = document.querySelector('img'); await i.decode(); return i.naturalWidth")
        #expect(width as? Int == 1)
        view.tearDown()
    }

    @Test func showingAMarkdownFileReadiesTheSpare() async {
        let spare = MarkdownWebViewSpare()
        let controller = MarkdownModeViewController(
            textController: TextModeViewController(), parentFolder: folder)
        controller.webViewSpare = spare
        controller.loadViewIfNeeded()
        controller.sourceDidChange()
        await controller.spareTask?.value

        #expect(spare.isReady)
    }

    private func webViews(in view: NSView) -> [WKWebView] {
        view.subviews.flatMap { child in
            (child as? WKWebView).map { [$0] } ?? webViews(in: child)
        }
    }

    private func text(of view: MarkdownPreviewView) async -> String {
        await view.evaluatePreviewScript(
            "return document.getElementById('tp-md-content')?.textContent ?? ''") as? String ?? ""
    }
}
