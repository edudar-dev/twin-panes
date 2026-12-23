import AppKit
import Foundation
import Testing

@testable import TextEditKit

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
