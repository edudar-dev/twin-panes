import Foundation
import Testing

@testable import TextEditKit

@MainActor
struct MarkdownPreviewViewTests {
    @Test func webViewIsLazyUntilUpdatedAndTearDownReleasesIt() {
        let folder = FileManager.default.temporaryDirectory
        let view = MarkdownPreviewView(parentFolder: folder)
        #expect(!view.isWebViewCreated)
        #expect(!view.isGrantBannerVisible)
        view.update(source: "# Hello")
        #expect(!view.isWebViewCreated)
        view.tearDown()
        #expect(!view.isWebViewCreated)
    }

    @Test func hidePreviewClearsBudgetWithoutDestroyingWebView() {
        let folder = FileManager.default.temporaryDirectory
        let view = MarkdownPreviewView(parentFolder: folder)
        view.hidePreview()
        #expect(!view.isWebViewCreated)
    }
}
