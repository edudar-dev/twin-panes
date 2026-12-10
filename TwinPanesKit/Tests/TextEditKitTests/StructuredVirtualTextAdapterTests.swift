import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

private let viewSize = NSSize(width: 600, height: 300)
private let shapingQueue = DispatchQueue(label: "StructuredVirtualTextAdapterTests.shaping")

@Suite @MainActor struct StructuredVirtualTextAdapterTests {
    private let queue = DispatchQueue(label: "StructuredVirtualTextAdapterTests")

    private func makeAdapter() -> StructuredVirtualTextAdapter {
        let adapter = StructuredVirtualTextAdapter(queue: queue, shapingQueue: shapingQueue)
        adapter.view.frame = NSRect(origin: .zero, size: viewSize)
        return adapter
    }

    /// Returns once what has been asked of the queue has reached the main actor.
    private func drain() async {
        await withCheckedContinuation { done in
            queue.async { DispatchQueue.main.async { done.resume() } }
        }
    }

    /// The document, then the rows in view.
    private func settle() async {
        await drain()
        await drain()
    }

    private func visibleTexts(_ adapter: StructuredVirtualTextAdapter) -> [String] {
        (adapter.textView.viewport?.visibleRows ?? []).compactMap { $0?.text }
    }

    @Test func aShownDocumentAppearsOnExactRowsWithItsColors() async {
        let adapter = makeAdapter()
        let token = SyntaxToken(range: NSRange(location: 0, length: 3), kind: .key)
        adapter.show(StructuredDocument(text: "key: 1\nnext\n", tokens: [token]))
        await settle()
        #expect(visibleTexts(adapter) == ["key: 1\n", "next\n", ""])
        let first = adapter.textView.viewport?.visibleRows.first.flatMap(\.self)
        #expect(first?.label == .line(1))
        #expect(first?.spans == [VirtualTextSpan(units: 0..<3, role: .syntax(.key))])
    }

    @Test func anotherDocumentReplacesTheOneShown() async {
        let adapter = makeAdapter()
        adapter.show(StructuredDocument(text: "first"))
        await settle()
        adapter.show(StructuredDocument(text: "second"))
        #expect(adapter.textView.content == nil)
        await settle()
        #expect(visibleTexts(adapter) == ["second"])
    }

    @Test func showingNothingClearsTheSurface() async {
        let adapter = makeAdapter()
        adapter.show(StructuredDocument(text: "first"))
        await settle()
        #expect(visibleTexts(adapter) == ["first"])
        adapter.show(nil)
        #expect(adapter.textView.content == nil)
        #expect(adapter.textView.viewport == nil)
    }

    @Test func aDocumentSupersededBeforeItIsReadyNeverAppears() async {
        let adapter = makeAdapter()
        queue.suspend()
        adapter.show(StructuredDocument(text: "superseded"))
        adapter.show(nil)
        queue.resume()
        await drain()
        #expect(adapter.textView.content == nil)
    }

    @Test func aDocumentSupersededOnceReadyButBeforeItIsShownNeverAppears() async {
        let adapter = makeAdapter()
        adapter.show(StructuredDocument(text: "superseded"))
        // Indexed and posted to the main actor, which this test has not yet given up.
        queue.sync {}
        adapter.show(nil)
        await drain()
        #expect(adapter.textView.content == nil)
    }

    @Test func theFactoryMakesANewViewerEachTime() {
        let factory: any VirtualTextViewerFactory = StructuredVirtualTextViewerFactory()
        let first = factory.makeVirtualTextViewer()
        let second = factory.makeVirtualTextViewer()
        #expect(first.viewController !== second.viewController)
        #expect((first.viewController.view as? VirtualTextView)?.content == nil)
    }
}
