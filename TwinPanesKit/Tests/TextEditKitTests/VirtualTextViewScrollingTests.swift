import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let rows: UInt64 = 1000
private let wheelPixels: Int32 = 48
private let shapingQueue = DispatchQueue(label: "virtual text view test shaping")

/// Answers, shapes and delivers until the view has nothing left to wait for.
@MainActor
private func settle(_ content: InMemoryVirtualText, shaping queue: DispatchQueue) async {
    repeat {
        content.answerAll()
        queue.sync {}
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    } while content.isWaiting
}

@MainActor
private func shown(_ content: InMemoryVirtualText) async -> VirtualTextView {
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return view
}

@MainActor
private func move(_ scroller: NSScroller, to value: Double) {
    scroller.doubleValue = value
    _ = scroller.target?.perform(scroller.action, with: scroller)
}

@MainActor
private func wheel(_ view: NSView, y: Int32) throws {
    let event = try #require(
        CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: y, wheel2: 0,
            wheel3: 0))
    view.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
}

@Test @MainActor func nothingIsAskedForUntilTheViewHasAHeight() {
    let content = InMemoryVirtualText(rowCount: rows)
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.content = content
    #expect(content.requests.isEmpty)

    view.setFrameSize(size)

    #expect(content.requests == [.around(0)])
}

@Test @MainActor func contentGivenToASizedViewIsAskedForAtOnce() {
    let content = InMemoryVirtualText(rowCount: rows)
    let view = VirtualTextView(frame: NSRect(origin: .zero, size: size))

    view.content = content

    #expect(content.requests == [.around(0)])
}

@Test @MainActor func theVerticalScrollerShowsAndMovesThePosition() async {
    let content = InMemoryVirtualText(rowCount: rows)
    let view = await shown(content)
    #expect(view.scroller.isEnabled)
    #expect(view.scroller.doubleValue == 0)
    #expect(view.scroller.knobProportion < 0.1)

    move(view.scroller, to: 1)
    await settle(content, shaping: shapingQueue)

    #expect(view.scroller.doubleValue == 1)
    #expect(view.viewport?.visibleRows.last??.text == "row \(rows - 1)")
}

@Test @MainActor func theWheelScrollsTheRows() async throws {
    let content = InMemoryVirtualText(rowCount: rows)
    let view = await shown(content)

    try wheel(view, y: -wheelPixels)

    #expect(view.viewport?.scroll.topRow == UInt64(Double(wheelPixels) / view.rowHeight))
    #expect(view.scroller.doubleValue > 0)
}

@Test @MainActor func anotherContentStartsAgainAndIgnoresTheOldOnesAnswers() async {
    let old = InMemoryVirtualText(rowCount: rows)
    let view = await shown(old)
    move(view.scroller, to: 1)
    let asked = old.requests.count
    let content = InMemoryVirtualText(rowCount: rows)

    view.content = content
    await settle(old, shaping: shapingQueue)
    await settle(content, shaping: shapingQueue)

    #expect(old.requests.count == asked)
    #expect(view.viewport?.visibleRows.first??.text == "row 0")
}

@Test @MainActor func aFailedReadReachesTheViewsHandler() {
    let content = InMemoryVirtualText(rowCount: rows)
    content.failure = CocoaError(.fileReadUnknown)
    let view = VirtualTextView(frame: NSRect(origin: .zero, size: size))
    var failures = 0
    view.onReadFailure = { _ in failures += 1 }
    view.content = content

    content.answerAll()

    #expect(failures == 1)
}
