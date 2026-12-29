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

/// Runs the preview's line mapping in a real page.
@MainActor
struct MarkdownScrollSyncTests {
    @Test func previewMovesForwardAtEveryStepThroughTheSource() async throws {
        let preview = await Self.loadedPreview()
        defer { preview.window?.close() }

        var offsets: [Double] = []
        for line in stride(from: 1.0, through: Self.lastSteppedLine, by: Self.lineStep) {
            offsets.append(try await Self.offset(of: preview, at: line))
        }

        let steps = zip(offsets, offsets.dropFirst()).map { $1 - $0 }
        #expect(steps.allSatisfy { $0 > 0 }, "\(offsets)")
    }

    @Test func aSourceLineInsideAParagraphShowsThatPartOfTheParagraph() async throws {
        let preview = await Self.loadedPreview()
        defer { preview.window?.close() }

        let offset = try await Self.offset(of: preview, at: Self.paragraphLine + 0.5)
        let middle = try await Self.number(
            preview,
            "const el = document.querySelector('[data-line=\\'3\\']');"
                + "return el.offsetTop + el.offsetHeight / 2")

        #expect(abs(offset - middle) < Self.offsetTolerance)
    }

    @Test func scrollingThePreviewReportsTheSourcePositionShowingThere() async throws {
        let preview = await Self.loadedPreview()
        defer { preview.window?.close() }
        let installed = try await Self.number(
            preview, "return window.__tpMdScrollInstalled ? 1 : 0")
        try #require(installed == 1)
        let offset = try await Self.offset(of: preview, at: Self.paragraphLine + 0.5)
        _ = try await Self.offset(of: preview, at: 1)

        let (lines, report) = AsyncStream.makeStream(of: Double.self)
        preview.onPreviewScrollToLine = { report.yield($0) }
        _ = await preview.evaluatePreviewScript("window.scrollTo(0, \(offset))")
        var reported: Double?
        for await line in lines {
            reported = line
            break
        }

        #expect(abs(try #require(reported) - Self.paragraphLine - 0.5) < Self.lineTolerance)
    }

    private nonisolated static let narrowSourceFraction = 0.25

    @Test(.timeLimit(.minutes(1)), arguments: [nil, narrowSourceFraction])
    func returningFromPreviewToSplitKeepsPreviewAtTopOfSource(splitFraction: Double?) async throws {
        let (window, modeController, preview) = try await splitAtMiddle()
        defer { window.close() }
        let textController = modeController.textController
        let sourceWidth = textController.view.frame.width
        let sourceBefore = textController.topVisibleLine
        // Establish the baseline from the laid-out source, after TextKit settles the
        // viewport. The first bounds notification can precede its final pixel rounding.
        let previewBefore = try await Self.offset(of: preview, at: sourceBefore)
        try #require(sourceBefore >= Self.targetLine - 1 && sourceBefore <= Self.targetLine + 1)
        try #require(previewBefore > 200)

        await Self.watchForResize(of: preview)
        modeController.setLayout(.preview)
        window.layoutIfNeeded()
        // The page takes the new width later, and keeps its line when it does.
        await Self.resize(of: preview)
        if let splitFraction { modeController.splitFraction = splitFraction }
        await Self.scrollByHandToTop(preview)
        try #require(try await Self.number(preview, "return window.scrollY") == 0)

        await Self.watchForResize(of: preview)
        modeController.setLayout(.split)
        window.layoutIfNeeded()
        await preview.finishScrolling()
        await Self.resize(of: preview)

        let sourceAfter = textController.topVisibleLine
        let previewAfter = try await Self.number(preview, "return window.scrollY")
        #expect(abs(sourceAfter - sourceBefore) < 1)
        if splitFraction == nil {
            #expect(abs(textController.view.frame.width - sourceWidth) < Self.offsetTolerance)
            #expect(
                abs(previewAfter - previewBefore) < Self.offsetTolerance,
                "source \(sourceBefore) -> \(sourceAfter), preview \(previewBefore) -> \(previewAfter)"
            )
        } else {
            // Measure the rendered heading at its new width without issuing a second
            // scroll. A second scroll can land on a different device pixel in WebKit.
            let headingTop = try await Self.number(
                preview,
                "return document.querySelector('[data-line=\\'\(Int(Self.targetLine))\\']')"
                    + ".getBoundingClientRect().top")
            #expect(
                abs(headingTop) < Self.offsetTolerance,
                "source \(sourceBefore) -> \(sourceAfter), preview \(previewAfter), heading \(headingTop)"
            )
        }
    }

    @Test(.timeLimit(.minutes(1))) func enablingFollowInPreviewKeepsTheEndInSplit() async throws {
        let (window, modeController, preview) = try await splitAtMiddle()
        defer { window.close() }
        let text = modeController.textController
        let middle = try await Self.offset(of: preview, at: text.topVisibleLine)
        await Self.watchForResize(of: preview)
        modeController.setLayout(.preview)
        window.layoutIfNeeded()
        await Self.resize(of: preview)
        text.followsEnd = true
        text.scrollToEnd()

        await Self.watchForResize(of: preview)
        modeController.setLayout(.split)
        window.layoutIfNeeded()
        await preview.finishScrolling()
        await Self.resize(of: preview)

        #expect(text.staysAtEnd)
        #expect(text.isScrolledToEnd)
        #expect(try await Self.number(preview, "return window.scrollY") > middle)
    }

    @Test(.timeLimit(.minutes(1))) func returningFromSourceRestoresScrollAfterImageReload()
        async throws
    {
        let document = Self.sectionedDocument + "![Image](relative.png)"
        let (window, controller, preview) = try await splitAtMiddle(document: document)
        defer { window.close() }
        let loads = preview.fullLoadCount

        controller.setLayout(.source)
        window.layoutIfNeeded()
        controller.setLayout(.split)
        window.layoutIfNeeded()
        let line = controller.textController.topVisibleLine
        await preview.waitForPageLoad()
        await preview.finishScrolling()

        try #require(preview.fullLoadCount == loads + 1)
        let restored = try await Self.number(preview, "return window.scrollY")
        let expected = try await Self.offset(of: preview, at: line)
        try #require(expected > 0)
        #expect(abs(restored - expected) < Self.offsetTolerance)
    }

    @Test(.timeLimit(.minutes(1))) func changingFoldersKeepsScrollSyncBeforeTheNextRender()
        async throws
    {
        let (window, controller, preview) = try await splitAtMiddle()
        defer { window.close() }
        let loads = preview.fullLoadCount
        let expected = try await Self.offset(of: preview, at: Self.targetLine)
        try #require(expected > 0)
        _ = try await Self.offset(of: preview, at: 1)

        controller.updateDocumentLocation(
            parentFolder: FileManager.default.temporaryDirectory.deletingLastPathComponent(),
            grantAccess: { _ in (false, nil) })
        let current = try await Self.offset(of: preview, at: Self.targetLine)
        #expect(abs(current - expected) < Self.offsetTolerance)

        preview.update(source: Self.sectionedDocument, immediate: true)
        await preview.waitForPageLoad()
        await preview.finishScrolling()
        try #require(preview.fullLoadCount == loads + 1)
        let restored = try await Self.number(preview, "return window.scrollY")
        #expect(abs(restored - expected) < Self.offsetTolerance)
    }

    private static let targetLine = 41.0

    private func splitAtMiddle(
        document: String = Self.sectionedDocument
    ) async throws -> (
        NSWindow, MarkdownModeViewController, MarkdownPreviewView
    ) {
        let textController = TextModeViewController()
        let modeController = MarkdownModeViewController(
            textController: textController, parentFolder: FileManager.default.temporaryDirectory)
        let size = NSSize(width: 800, height: 300)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = modeController
        window.setContentSize(size)
        await textController.load(InMemoryByteSource(data: Data(document.utf8)))
        window.layoutIfNeeded()

        modeController.setLayout(.split)
        window.layoutIfNeeded()
        let preview = try #require(modeController.previewView)
        await preview.waitForPageLoad()
        window.layoutIfNeeded()

        textController.scrollToLine(Self.targetLine)
        window.layoutIfNeeded()
        return (window, modeController, preview)
    }

    @Test(.timeLimit(.minutes(1))) func narrowingThePreviewKeepsItsSourceLine() async throws {
        let preview = await Self.loadedPreview()
        // Held here: the preview does not keep the window it was loaded in.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = preview
        window.layoutIfNeeded()
        _ = try await Self.offset(of: preview, at: Self.tailLine)
        await Self.watchForResize(of: preview)

        window.setContentSize(NSSize(width: 250, height: 200))
        window.layoutIfNeeded()
        await Self.resize(of: preview)
        let kept = try await Self.number(preview, "return window.scrollY")

        let wanted = try await Self.offset(of: preview, at: Self.tailLine)
        #expect(abs(kept - wanted) < Self.offsetTolerance)
    }

    /// A tail paragraph, below enough wrapped text to move when the width changes.
    private static let tailLine = 20.0

    private static let sectionedDocument =
        (1...60).map {
            "## Section \($0)\n\n"
                + String(repeating: "Paragraph text for section \($0). ", count: 4) + "\n\n"
        }.joined()

    /// One page pixel of the paragraph, as a fraction of its line.
    private static let lineTolerance = 0.01
    private static let paragraphLine = 3.0
    private static let lineStep = 0.25
    private static let lastSteppedLine = 9.0
    private static let offsetTolerance = 1.0

    /// A heading, a long paragraph, adjacent blocks without a blank line, and a long tail.
    private static let document =
        "# Title\n\n" + String(repeating: "wrapped paragraph words ", count: 200)
        + "\n\n## Section\nAdjacent text\n\n\n\nAfter a wide gap\n\n"
        + String(repeating: "Tail paragraph.\n\n", count: 40)

    private static func loadedPreview() async -> MarkdownPreviewView {
        let preview = MarkdownPreviewView(parentFolder: FileManager.default.temporaryDirectory)
        let size = NSSize(width: 400, height: 200)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = preview
        window.setContentSize(size)
        window.layoutIfNeeded()
        preview.update(source: document, immediate: true)
        await preview.waitForPageLoad()
        window.layoutIfNeeded()
        return preview
    }

    private static func watchForResize(of preview: MarkdownPreviewView) async {
        _ = await preview.evaluatePreviewScript(
            "window.resized = new Promise(done => addEventListener('resize', done, {once: true}))")
    }

    /// Returns once the page has handled the resize watched for, its own listener first.
    private static func resize(of preview: MarkdownPreviewView) async {
        _ = await preview.evaluatePreviewScript("await window.resized")
    }

    /// Scrolls as the user would, and returns once the page has reported it. The report is
    /// asynchronous: one still on its way after a switch to Split would move the source.
    private static func scrollByHandToTop(_ preview: MarkdownPreviewView) async {
        let (lines, report) = AsyncStream.makeStream(of: Double.self)
        let forward = preview.onPreviewScrollToLine
        preview.onPreviewScrollToLine = { line in
            forward?(line)
            report.yield(line)
        }
        defer { preview.onPreviewScrollToLine = forward }
        _ = await preview.evaluatePreviewScript("window.scrollTo(0, 0)")
        for await line in lines where line <= 1 { break }
    }

    private static func offset(
        of preview: MarkdownPreviewView, at line: Double
    ) async throws
        -> Double
    {
        preview.scrollToSourceLine(line)
        await preview.finishScrolling()
        return try await number(preview, "return window.scrollY")
    }

    private static func number(
        _ preview: MarkdownPreviewView, _ script: String
    ) async throws
        -> Double
    {
        try #require(await preview.evaluatePreviewScript(script) as? Double)
    }
}
