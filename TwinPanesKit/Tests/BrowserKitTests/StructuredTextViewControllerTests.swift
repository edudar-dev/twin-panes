import AppKit
import Synchronization
import Testing
import TwinPanesCore

@testable import BrowserKit

@MainActor
@Suite struct StructuredTextViewControllerTests {
    private final class Loads: Sendable {
        let urls = Mutex<[URL]>([])
    }

    private func block(_ queue: DispatchQueue, until gate: DispatchSemaphore) async {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume()
                gate.wait()
            }
        }
    }

    private func drain(_ queue: DispatchQueue) async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    @Test func supersededQueuedLoadsAreSkippedAndReleaseTheirScopes() async {
        let queue = DispatchQueue(label: "StructuredTextTests.superseded")
        let gate = DispatchSemaphore(value: 0)
        await block(queue, until: gate)
        let loads = Loads()
        let viewer = StructuredTextViewController(loadQueue: queue) { url, _, _ in
            loads.urls.withLock { $0.append(url) }
            return StructuredDocument(text: url.lastPathComponent)
        }
        _ = viewer.view
        let superseded = URL(fileURLWithPath: "/superseded.json")
        let latest = URL(fileURLWithPath: "/latest.json")
        var scope: SecurityScope? = SecurityScope(url: superseded)
        weak var releasedScope = scope
        viewer.show(superseded, format: .json, pretty: true, scope: scope)
        viewer.show(latest, format: .json, pretty: true, scope: nil)
        scope = nil
        await withCheckedContinuation { continuation in
            viewer.onLoadFinished = { continuation.resume() }
            gate.signal()
        }
        viewer.onLoadFinished = nil
        #expect(loads.urls.withLock { $0 } == [latest])
        #expect(viewer.displayedText == latest.lastPathComponent)
        #expect(releasedScope == nil)
    }

    @Test func clearingTheViewerSkipsQueuedLoadsAndReleasesTheirScopes() async {
        let queue = DispatchQueue(label: "StructuredTextTests.clear")
        let gate = DispatchSemaphore(value: 0)
        await block(queue, until: gate)
        let loads = Loads()
        let viewer = StructuredTextViewController(loadQueue: queue) { url, _, _ in
            loads.urls.withLock { $0.append(url) }
            return StructuredDocument(text: "superseded")
        }
        _ = viewer.view
        let url = URL(fileURLWithPath: "/cleared.json")
        var scope: SecurityScope? = SecurityScope(url: url)
        weak var releasedScope = scope
        viewer.show(url, format: .json, pretty: true, scope: scope)
        viewer.show(nil, format: nil, pretty: false, scope: nil)
        scope = nil
        gate.signal()
        await drain(queue)
        #expect(loads.urls.withLock { $0.isEmpty })
        #expect(viewer.displayedText.isEmpty)
        #expect(releasedScope == nil)
    }

    @Test func retargetingClearsPreviousTextAndNoticeBeforeTheNextLoadFinishes() async {
        let queue = DispatchQueue(label: "StructuredTextTests.loading")
        let viewer = StructuredTextViewController(loadQueue: queue) { url, _, _ in
            StructuredDocument(text: url.lastPathComponent, notice: "previous notice")
        }
        _ = viewer.view
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = { finished.resume() }
            viewer.show(
                URL(fileURLWithPath: "/first.json"), format: .json, pretty: true, scope: nil)
        }
        viewer.onLoadFinished = nil
        let gate = DispatchSemaphore(value: 0)
        await block(queue, until: gate)
        viewer.show(URL(fileURLWithPath: "/next.json"), format: .json, pretty: true, scope: nil)
        #expect(viewer.displayedText.isEmpty)
        #expect(viewer.displayedNotice == nil)
        gate.signal()
        await drain(queue)
    }

    @Test func readErrorsClearTextAndPresentTheUnderlyingFailure() async {
        let queue = DispatchQueue(label: "StructuredTextTests.error")
        let failure = POSIXError(.EACCES)
        let viewer = StructuredTextViewController(loadQueue: queue) { _, _, _ in throw failure }
        _ = viewer.view
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = { finished.resume() }
            viewer.show(
                URL(fileURLWithPath: "/denied.json"), format: .json, pretty: true, scope: nil)
        }
        viewer.onLoadFinished = nil
        #expect(viewer.displayedText.isEmpty)
        #expect(viewer.displayedNotice?.contains(failure.localizedDescription) == true)
    }

    @Test func appearanceChangesAdaptSyntaxColorsWithoutReadingAgain() async throws {
        let queue = DispatchQueue(label: "StructuredTextTests.appearance")
        let loads = Loads()
        let text = "key"
        let viewer = StructuredTextViewController(loadQueue: queue) { url, _, _ in
            loads.urls.withLock { $0.append(url) }
            return StructuredDocument(
                text: text,
                tokens: [
                    SyntaxToken(range: NSRange(location: 0, length: text.utf16.count), kind: .key)
                ])
        }
        let light = try #require(NSAppearance(named: .aqua))
        let dark = try #require(NSAppearance(named: .darkAqua))
        viewer.view.appearance = light
        let url = URL(fileURLWithPath: "/appearance.json")
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = { finished.resume() }
            viewer.show(url, format: .json, pretty: true, scope: nil)
        }
        viewer.onLoadFinished = nil
        let lightColor = try resolvedForegroundColor(in: viewer, appearance: light)
        viewer.view.appearance = dark
        viewer.view.layoutSubtreeIfNeeded()
        let darkColor = try resolvedForegroundColor(in: viewer, appearance: dark)
        await drain(queue)
        #expect(lightColor != darkColor)
        #expect(viewer.displayedText == text)
        #expect(loads.urls.withLock { $0 } == [url])
    }

    private static let viewerWidth: CGFloat = 300
    private static let viewerHeight: CGFloat = 200
    private static let longLineLength = 400
    private static let linesAfterLongLine = 300
    private static let longLine = String(repeating: "x ", count: longLineLength / 2)
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static var longLineWidth: CGFloat {
        (longLine as NSString).size(withAttributes: [.font: font]).width
    }
    private static let resizeDelta: CGFloat = 40

    private func loadedViewer(
        pretty: Bool
    ) async -> (viewer: StructuredTextViewController, window: NSWindow) {
        let queue = DispatchQueue(label: "StructuredTextTests.wrapping")
        let shortLines = String(repeating: "short\n", count: Self.linesAfterLongLine)
        let text = Self.longLine + "\n" + shortLines
        let viewer = StructuredTextViewController(loadQueue: queue) { _, _, _ in
            StructuredDocument(text: text)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.viewerWidth, height: Self.viewerHeight),
            styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSView(frame: window.contentLayoutRect)
        window.contentView = host
        viewer.view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(viewer.view)
        NSLayoutConstraint.activate([
            viewer.view.topAnchor.constraint(equalTo: host.topAnchor),
            viewer.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            viewer.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            viewer.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = { finished.resume() }
            viewer.show(
                URL(fileURLWithPath: "/wide.json"), format: .json, pretty: pretty, scope: nil)
        }
        viewer.onLoadFinished = nil
        window.displayIfNeeded()
        viewer.view.layoutSubtreeIfNeeded()
        return (viewer, window)
    }

    /// Lays out what drawing on screen would. TextKit 1 otherwise does it at some later
    /// point, and the view grows to its longest line only then.
    private func layOutVisibleText(of textView: NSTextView) throws {
        // Asking a TextKit 2 view for its layout manager would switch it to TextKit 1.
        try #require(textView.textLayoutManager == nil)
        let layoutManager = try #require(textView.layoutManager)
        let container = try #require(textView.textContainer)
        layoutManager.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
    }

    @Test func prettyModeKeepsLongLinesOnOneRowAndScrollsHorizontally() async throws {
        let (viewer, window) = await loadedViewer(pretty: true)
        defer { window.contentView = nil }
        let scrollView = try #require(viewer.textView.enclosingScrollView)
        window.setContentSize(
            NSSize(width: Self.viewerWidth + Self.resizeDelta, height: Self.viewerHeight))
        viewer.view.layoutSubtreeIfNeeded()
        try layOutVisibleText(of: viewer.textView)
        #expect(viewer.textView.frame.width >= Self.longLineWidth)
        #expect(scrollView.hasHorizontalScroller)
    }

    @Test func switchingFromTextToPrettyScrollsHorizontally() async throws {
        let (viewer, window) = await loadedViewer(pretty: false)
        defer { window.contentView = nil }
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = { finished.resume() }
            viewer.show(
                URL(fileURLWithPath: "/wide.json"), format: .json, pretty: true, scope: nil)
        }
        viewer.onLoadFinished = nil
        window.displayIfNeeded()
        viewer.view.layoutSubtreeIfNeeded()
        let scrollView = try #require(viewer.textView.enclosingScrollView)
        try layOutVisibleText(of: viewer.textView)
        #expect(viewer.textView.frame.width >= Self.longLineWidth)
        #expect(scrollView.hasHorizontalScroller)
    }

    @Test func textModeWrapsLongLinesToTheViewerWidth() async throws {
        let (viewer, window) = await loadedViewer(pretty: false)
        defer { window.contentView = nil }
        let scrollView = try #require(viewer.textView.enclosingScrollView)
        #expect(viewer.textView.frame.width <= scrollView.contentSize.width)
        #expect(!scrollView.hasHorizontalScroller)
    }

    private func resolvedForegroundColor(
        in viewer: StructuredTextViewController, appearance: NSAppearance
    ) throws -> NSColor {
        let color = try #require(
            viewer.textView.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil)
                as? NSColor)
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) }
        return try #require(resolved)
    }

    @Test func deallocatedViewersSkipTheirQueuedLoads() async {
        let queue = DispatchQueue(label: "StructuredTextTests.deallocated")
        let gate = DispatchSemaphore(value: 0)
        await block(queue, until: gate)
        let loads = Loads()
        var viewer: StructuredTextViewController? = StructuredTextViewController(loadQueue: queue) {
            url, _, _ in
            loads.urls.withLock { $0.append(url) }
            return StructuredDocument(text: "superseded")
        }
        viewer?.show(URL(fileURLWithPath: "/closed.json"), format: .json, pretty: true, scope: nil)
        weak var releasedViewer = viewer
        viewer = nil
        gate.signal()
        await drain(queue)
        #expect(releasedViewer == nil)
        #expect(loads.urls.withLock { $0.isEmpty })
    }

    @Test func supersededRunningLoadKeepsItsScopeUntilItFinishesAndNeverPublishes() async {
        let queue = DispatchQueue(label: "StructuredTextTests.running")
        let gate = DispatchSemaphore(value: 0)
        let first = URL(fileURLWithPath: "/running.json")
        let latest = URL(fileURLWithPath: "/latest.json")
        var scope: SecurityScope? = SecurityScope(url: first)
        weak var releasedScope = scope
        var viewer: StructuredTextViewController?
        await withCheckedContinuation { entered in
            viewer = StructuredTextViewController(loadQueue: queue) { url, _, _ in
                if url == first {
                    entered.resume()
                    gate.wait()
                }
                return StructuredDocument(text: url.lastPathComponent)
            }
            _ = viewer?.view
            viewer?.show(first, format: .json, pretty: true, scope: scope)
        }
        guard let viewer else {
            gate.signal()
            Issue.record("The viewer must exist before loading starts")
            return
        }
        viewer.show(latest, format: .json, pretty: true, scope: nil)
        scope = nil
        #expect(releasedScope != nil)
        var completions = 0
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = {
                completions += 1
                finished.resume()
            }
            gate.signal()
        }
        viewer.onLoadFinished = nil
        #expect(completions == 1)
        #expect(viewer.displayedText == latest.lastPathComponent)
        #expect(releasedScope == nil)
    }
}
