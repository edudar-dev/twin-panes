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

    @Test func restoredSplitFractionSurvivesPreLayoutSplitTransition() async {
        let textController = TextModeViewController()
        let modeController = MarkdownModeViewController(
            textController: textController, parentFolder: FileManager.default.temporaryDirectory)
        var fractionChanges: [Double] = []
        modeController.onSplitFractionChange = { fractionChanges.append($0) }

        modeController.splitFraction = 0.3
        modeController.setLayout(.split)
        await modeController.finishPreviewUpdates()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = modeController
        window.setContentSize(NSSize(width: 800, height: 600))
        window.layoutIfNeeded()

        #expect(abs(modeController.splitFraction - 0.3) < 0.001)
        #expect(fractionChanges.isEmpty)
        let splitView = textController.view.superview as? NSSplitView
        let available = 800 - (splitView?.dividerThickness ?? 1)
        #expect(abs(textController.view.frame.width - round(available * 0.3)) <= 2)

        var sawClearedPreviewInCallback = false
        modeController.onLayoutChange = { newLayout in
            if newLayout == .source {
                sawClearedPreviewInCallback = modeController.previewView == nil
            }
        }
        modeController.tearDownPreview()
        #expect(sawClearedPreviewInCallback)
    }

    @Test func scrollingThroughAWrappedLineAdvancesTheTopPositionContinuously() async throws {
        let textController = TextModeViewController()
        let window = Self.hostWindow(textController)
        defer { window.close() }
        await textController.load(InMemoryByteSource(data: Data(Self.wrappedDocument.utf8)))
        window.layoutIfNeeded()

        textController.scrollToLine(Self.wrappedLine)
        let clip = try #require(textController.textView.enclosingScrollView).contentView
        let start = clip.bounds.origin.y
        var positions = [textController.topVisibleLine]
        for step in 1...Self.scrollSteps {
            clip.scroll(to: NSPoint(x: 0, y: start + CGFloat(step) * Self.scrollStep))
            positions.append(textController.topVisibleLine)
        }

        #expect(zip(positions, positions.dropFirst()).allSatisfy { $0 < $1 }, "\(positions)")
        #expect(positions.allSatisfy { $0 >= Self.wrappedLine && $0 < Self.wrappedLine + 1 })
    }

    @Test func scrollingToAPositionInsideAWrappedLineReportsThatPosition() async {
        let textController = TextModeViewController()
        let window = Self.hostWindow(textController)
        defer { window.close() }
        await textController.load(InMemoryByteSource(data: Data(Self.wrappedDocument.utf8)))
        window.layoutIfNeeded()

        let halfway = Self.wrappedLine + 0.5
        textController.scrollToLine(halfway)

        #expect(abs(textController.topVisibleLine - halfway) < Self.positionTolerance)
    }

    /// A short line, one paragraph long enough to fill several screens, then more lines.
    private static let wrappedDocument =
        "Heading\n" + String(repeating: "wrapped paragraph words ", count: 400) + "\n"
        + String(repeating: "Tail line\n", count: 80)
    private static let wrappedLine = 2.0
    private static let scrollStep: CGFloat = 7
    private static let scrollSteps = 20
    /// Half a display row of the wrapped paragraph, as a fraction of its line.
    private static let positionTolerance = 0.02

    private static func hostWindow(_ controller: NSViewController) -> NSWindow {
        let size = NSSize(width: 500, height: 250)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(size)
        return window
    }

    @Test func scrollToLineClampsAndIgnoresNonFiniteInput() async {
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

        textController.scrollToLine(.nan)
        textController.scrollToLine(.infinity)
        textController.scrollToLine(-.infinity)
        #expect(textController.topVisibleLine < 5)

        textController.scrollToLine(120)
        #expect(textController.topVisibleLine > 50)

        textController.scrollToLine(100_000)
        #expect(textController.topVisibleLine > 50)
    }
}
