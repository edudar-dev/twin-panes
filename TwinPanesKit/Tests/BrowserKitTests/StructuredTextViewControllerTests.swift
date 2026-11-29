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
