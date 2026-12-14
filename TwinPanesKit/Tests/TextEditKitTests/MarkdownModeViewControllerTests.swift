import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private struct InMemoryByteSource: ByteReading {
    let data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

@MainActor
struct MarkdownModeViewControllerTests {
    @Test func scrollingWrappedTextUpdatesTopVisibleLineAndFiresCallback() async throws {
        let textController = TextModeViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 250),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = textController
        window.setContentSize(NSSize(width: 500, height: 250))
        let markdown = (1...180).map { "Line \($0): paragraph content\n" }.joined()
        await textController.load(InMemoryByteSource(data: Data(markdown.utf8)))
        window.layoutIfNeeded()

        var reportedLines: [Double] = []
        textController.onViewportScroll = { line in
            reportedLines.append(line)
        }

        let scrollView = try #require(textController.textView.enclosingScrollView)
        let clip = scrollView.contentView
        let targetY = max(0, textController.textView.frame.height - clip.bounds.height - 20)
        clip.scroll(to: NSPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(clip)

        #expect(textController.topVisibleLine > 50)
        #expect((reportedLines.last ?? 0) > 50)
    }

    @Test func defaultsToSourceWithLazyWebKitAndRemembersPreviewLayout() async throws {
        let textController = TextModeViewController()
        let folder = FileManager.default.temporaryDirectory
        let modeController = MarkdownModeViewController(
            textController: textController, parentFolder: folder)
        modeController.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        modeController.view.layoutSubtreeIfNeeded()

        #expect(modeController.layout == .source)
        #expect(modeController.previewView == nil)
        #expect(!textController.view.isHidden)

        // First toggle from Source enters Split and lazily creates MarkdownPreviewView.
        modeController.togglePreview()
        await modeController.finishPreviewUpdates()
        #expect(modeController.layout == .split)
        #expect(modeController.previewView != nil)
        #expect(modeController.previewView?.isWebViewCreated == true)
        #expect(!textController.view.isHidden)
        #expect(modeController.previewView?.isHidden == false)

        // Switch to Preview, toggle back to Source (keeps WebKit alive), toggle again -> Preview.
        modeController.setLayout(.preview)
        #expect(textController.view.isHidden)
        #expect(modeController.previewView?.isHidden == false)

        modeController.togglePreview()
        #expect(modeController.layout == .source)
        #expect(modeController.previewView != nil)
        #expect(modeController.previewView?.isHidden == true)

        modeController.togglePreview()
        #expect(modeController.layout == .preview)

        modeController.tearDownPreview()
        #expect(modeController.layout == .source)
        #expect(modeController.previewView == nil)
    }

    @Test func splitFractionClampsWithinSafeBounds() {
        let textController = TextModeViewController()
        let folder = FileManager.default.temporaryDirectory
        let modeController = MarkdownModeViewController(
            textController: textController, parentFolder: folder)

        modeController.splitFraction = 0.01
        #expect(modeController.splitFraction == 0.15)
        modeController.splitFraction = 0.99
        #expect(modeController.splitFraction == 0.85)
        modeController.splitFraction = 0.42
        #expect(modeController.splitFraction == 0.42)
    }
}
