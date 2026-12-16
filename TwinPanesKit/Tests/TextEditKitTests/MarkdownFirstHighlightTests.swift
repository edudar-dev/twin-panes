import AppKit
import Synchronization
import Testing

@testable import TextEditKit

/// How soon the syntax colors of newly shown text reach the screen (#201).
@MainActor
struct MarkdownFirstHighlightTests {
    /// Long enough that only cancellation ends it during a test, short enough to fail soon.
    private static let abandonedPause: Duration = .seconds(20)

    private final class PauseLog: Sendable {
        private let state = Mutex((taken: 0, cancelled: false))
        var taken: Int { state.withLock { $0.taken } }
        var cancelled: Bool { state.withLock { $0.cancelled } }
        func take() { state.withLock { $0.taken += 1 } }
        func cancel() { state.withLock { $0.cancelled = true } }
    }

    private let source = "# Heading\n\nA **bold** word.\n"

    /// TextKit 2 draws each paragraph in its own subview, so redrawing only the text view
    /// leaves the old colors on screen.
    @Test func paintedColorsMarkEveryTextSubviewForRedraw() async throws {
        let fixture = try await WindowFixture(utf8(source))
        let view = fixture.textView
        fixture.window.displayIfNeeded()
        let views = drawingViews(under: view)
        try #require(!views.isEmpty)
        // The window is never on screen, so draw the layers as a display pass would.
        views.forEach { $0.layer?.displayIfNeeded() }
        try #require(views.filter(awaitsRedraw).isEmpty)

        let highlighting = MarkdownHighlighting(textView: view)
        var stale: [NSView]?
        highlighting.didPaint = { [self] in
            stale = drawingViews(under: view).filter { !awaitsRedraw($0) }
        }
        highlighting.highlightNow()
        await highlighting.finish()

        #expect(try #require(stale).isEmpty)
    }

    @Test func enablingAndReloadingHighlightWithoutTheTypingDebounce() async throws {
        let fixture = try await WindowFixture(utf8(source))
        let log = PauseLog()
        fixture.controller.markdownTypingPause = { _ in log.take() }
        fixture.controller.setMarkdownSourceHighlighting(true)
        await fixture.controller.finishMarkdownHighlighting()
        await fixture.controller.load(fixture.shown)
        await fixture.controller.finishMarkdownHighlighting()

        #expect(log.taken == 0)
    }

    @Test func newTextEndsAPendingTypingDebounce() async throws {
        let fixture = try await WindowFixture(utf8(source))
        let log = PauseLog()
        let (started, events) = AsyncStream<Void>.makeStream()
        let highlighting = MarkdownHighlighting(
            textView: fixture.textView,
            pause: { _ in
                events.yield(())
                do {
                    try await Task.sleep(for: Self.abandonedPause)
                } catch {
                    log.cancel()
                }
            })
        highlighting.schedule()
        var start = started.makeAsyncIterator()
        await start.next()
        highlighting.highlightNow()
        await highlighting.finish()

        #expect(log.cancelled)
    }

    /// The layer's flag: `NSView.needsDisplay` reads back false on TextKit's layer-backed views.
    private func awaitsRedraw(_ view: NSView) -> Bool {
        view.layer?.needsDisplay() == true
    }

    /// The descendants that draw their own content; the rest only contain them.
    private func drawingViews(under view: NSView) -> [NSView] {
        view.subviews.flatMap { child in
            (child.wantsUpdateLayer ? [] : [child]) + drawingViews(under: child)
        }
    }
}
