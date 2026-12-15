import Foundation
import Testing

@testable import TextEditKit

@MainActor
struct MarkdownPreviewViewTests {
    @Test func immediateUpdateCreatesWebViewAndTearDownResetsState() async {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        view.hasParentFolderGrant = { false }
        #expect(!view.isWebViewCreated && !view.isGrantBannerVisible)
        view.update(source: "![pic](pic.png)\n\n# Hello", immediate: true)
        await view.finishUpdates()
        #expect(view.isWebViewCreated && view.isGrantBannerVisible && view.fullLoadCount == 1)
        view.tearDown()
        #expect(!view.isWebViewCreated && !view.isGrantBannerVisible)
    }

    @Test func waitForPageLoadReturnsAfterTheFullPageHasLoaded() async {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        view.update(source: "# Hello\n\nneedle", immediate: true)
        await view.waitForPageLoad()
        let text =
            await view.evaluatePreviewScript(
                "return document.getElementById('tp-md-content')?.textContent ?? ''") as? String
        #expect(text?.contains("needle") == true)
        await view.waitForPageLoad()
    }

    @Test func waitForPageLoadReturnsWhenTornDownBeforeTheLoadFinishes() async {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        view.update(source: "# Hello", immediate: true)
        await view.finishUpdates()
        let waiter = Task { await view.waitForPageLoad() }
        view.tearDown()
        await waiter.value
        #expect(!view.isWebViewCreated)
    }

    @Test func tearDownCancelsInFlightRenderBeforeWebViewCreation() async {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        view.update(source: "# Heavy\n\nBody", immediate: true)
        view.tearDown()
        try? await Task.sleep(for: .milliseconds(100))
        await view.finishUpdates()
        #expect(!view.isWebViewCreated && view.fullLoadCount == 0)
    }

    @Test func hidePreviewCancelsDebounceAndForcesFullReloadForRelativeImages() async {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        view.update(source: "![pic](pic.png)\n\nInitial", immediate: true)
        await view.finishUpdates()
        view.update(source: "![pic](pic.png)\n\nEdited", immediate: false)
        view.hidePreview()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(view.isWebViewCreated && view.fullLoadCount == 1 && view.domPatchCount == 0)
        view.update(source: "![pic](pic.png)\n\nReturned", immediate: true)
        await view.finishUpdates()
        #expect(view.fullLoadCount == 2)
        view.tearDown()
    }

    @Test func routeClickedLinkAndAppearanceUpdates() {
        let view = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        var rel: [String] = []
        var ext: [URL] = []
        view.onOpenRelativeLink = { rel.append($0) }
        view.onOpenExternalURL = { ext.append($0) }
        view.routeClickedLink(URL(string: "tp-md://link?to=docs%2Fguide.md")!)
        view.routeClickedLink(URL(string: "https://example.com/path")!)
        view.routeClickedLink(URL(string: "file:///etc/passwd")!)
        view.routeClickedLink(URL(string: "tp-md://doc/#caf%C3%A9")!)
        #expect(rel == ["docs/guide.md"])
        #expect(ext == [URL(string: "https://example.com/path")!])
        view.appearance = .init(named: .darkAqua)
        view.viewDidChangeEffectiveAppearance()
    }
}
