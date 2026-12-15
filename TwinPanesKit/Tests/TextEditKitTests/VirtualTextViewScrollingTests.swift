import AppKit
import Synchronization
import Testing
import WorkspaceKit

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let rows: UInt64 = 1000
private let farRow: UInt64 = 500
private let longRow = String(repeating: "long ", count: 200)
private let wheelPixels: Int32 = 48
private let shapingQueue = DispatchQueue(label: "virtual text view test shaping")

/// Answers, shapes and delivers until the view has nothing left to wait for.
@MainActor
func settle(_ content: InMemoryVirtualText, shaping queue: DispatchQueue) async {
    repeat {
        content.answerAll()
        queue.sync {}
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    } while content.isWaiting
}

@MainActor
private func shown(
    _ content: InMemoryVirtualText,
    scrollers: VirtualScrollers = VirtualScrollers(animateTransitions: false)
) async -> VirtualTextView {
    let view = VirtualTextView(shapingQueue: shapingQueue, scrollers: scrollers)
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
private func wheel(_ view: NSView, x: Int32 = 0, y: Int32 = 0) throws {
    let event = try #require(
        CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x,
            wheel3: 0))
    view.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
}

@Test @MainActor func nothingIsAskedForUntilTheViewHasAHeight() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.content = content
    #expect(content.requests.isEmpty)

    view.setFrameSize(size)

    #expect(content.requests == [.around(0)])
}

@Test @MainActor func contentGivenToASizedViewIsAskedForAtOnce() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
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

@Test @MainActor func shortRowsNeedNoHorizontalScroller() async throws {
    let view = await shown(InMemoryVirtualText(rowCount: rows))

    try wheel(view, x: -wheelPixels)

    #expect(view.horizontalScroller.isHidden)
    #expect(view.horizontalOffset == 0)
}

@Test(arguments: [NSScroller.Style.legacy, .overlay])
@MainActor func aLongRowGivesTheHorizontalScrollerItsExtentOnceLoaded(
    style: NSScroller.Style
) async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { $0 == farRow ? longRow : "row \($0)" }
    let view = await shown(
        content, scrollers: VirtualScrollers(styleProvider: { style }, animateTransitions: false))
    let fullHeight = view.viewport?.scroll.viewHeight ?? 0
    #expect(view.horizontalScroller.isHidden)

    view.viewport?.move { $0.scroll(by: Double(farRow) * view.rowHeight) }
    await settle(content, shaping: shapingQueue)

    #expect(!view.horizontalScroller.isHidden)
    #expect(view.horizontalScroller.knobProportion < 0.5)
    if style == .legacy {
        #expect(
            view.viewport?.scroll.viewHeight == fullHeight - view.horizontalScroller.frame.height)
    } else {
        #expect(view.viewport?.scroll.viewHeight == fullHeight)
    }
}

@Test @MainActor func theExtentStaysWhenTheLongRowScrollsAway() async throws {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { $0 == 0 ? longRow : "row \($0)" }
    let view = await shown(content)
    move(view.horizontalScroller, to: 1)
    let atEnd = view.horizontalOffset

    view.viewport?.move { $0.scroll(by: Double(farRow) * view.rowHeight) }
    await settle(content, shaping: shapingQueue)

    #expect(atEnd > 0)
    #expect(view.horizontalOffset == atEnd)
    #expect(view.horizontalScroller.doubleValue == 1)
}

@Test @MainActor func theWheelScrollsSidewaysAsFarAsTheWidestRow() async throws {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content)

    try wheel(view, x: -wheelPixels)
    #expect(view.horizontalOffset == Double(wheelPixels))
    try wheel(view, x: wheelPixels * 2)

    #expect(view.horizontalOffset == 0)
}

@Test @MainActor func widerViewsPullTheOffsetBack() async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content)
    move(view.horizontalScroller, to: 1)
    let narrow = view.horizontalOffset

    view.setFrameSize(NSSize(width: size.width * 2, height: size.height))

    #expect(view.horizontalOffset == narrow - size.width)
}

@Test @MainActor func anotherContentStartsAgainAndIgnoresTheOldOnesAnswers() async {
    let old = InMemoryVirtualText(rowCount: rows)
    old.text = { _ in longRow }
    let view = await shown(old)
    move(view.horizontalScroller, to: 1)
    move(view.scroller, to: 1)
    let asked = old.requests.count
    let content = InMemoryVirtualText(rowCount: rows)

    view.content = content
    await settle(old, shaping: shapingQueue)
    await settle(content, shaping: shapingQueue)

    #expect(old.requests.count == asked)
    #expect(view.horizontalOffset == 0)
    #expect(view.horizontalScroller.isHidden)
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

/// AppKit hands a drag to the deepest view registered for it, else to the window, which
/// opens dropped files (D77, docs/spec/editors.md#read-only-large-text-viewer).
@Test @MainActor func nothingInTheViewTakesADragSoAFileDropReachesTheWindow() async {
    let view = await shown(InMemoryVirtualText(rowCount: rows))

    #expect(([view] + view.subviews).allSatisfy { $0.registeredDraggedTypes.isEmpty })
}

@Test @MainActor func successiveReflowsKeepAnUnloadedByteAnchor() async {
    let original = InMemoryVirtualText(rowCount: rows)
    let view = await shown(original)
    let byte = farRow * InMemoryVirtualText.bytesPerRow
    view.viewport?.move { $0.jump(toByte: byte) }
    await settle(original, shaping: shapingQueue)
    view.replaceContentPreservingPosition(InMemoryVirtualText(rowCount: rows))
    view.replaceContentPreservingPosition(InMemoryVirtualText(rowCount: rows))
    #expect(view.viewport?.scroll.anchoredStart == byte)
}

@Test @MainActor func reflowKeepsAnUnloadedExactRow() async throws {
    let original = InMemoryVirtualText(rowCount: rows)
    let view = await shown(original)
    view.viewport?.move { $0.setKnobValue(0.5) }
    let top = try #require(view.viewport?.scroll.topRow)
    view.replaceContentPreservingPosition(InMemoryVirtualText(rowCount: rows))
    #expect(view.viewport?.scroll.anchoredStart == top * InMemoryVirtualText.bytesPerRow)
}

@Test @MainActor func wrappedTextCannotScrollHorizontally() async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content)
    view.wraps = true
    view.scrollHorizontally(to: 100)
    #expect(view.horizontalOffset == 0)
}

@Test(arguments: [NSScroller.Style.legacy, .overlay])
@MainActor func wrappingAndResizingPreserveSelectionAndColumn(style: NSScroller.Style) async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in "abcdefghi" }
    let scrollers = VirtualScrollers(styleProvider: { style }, animateTransitions: false)
    let view = await shown(content, scrollers: scrollers)
    view.setFrameSize(NSSize(width: 60 + scrollers.reservedWidth, height: size.height))
    view.selection = VirtualTextSelection(anchor: 2, head: 6)
    view.scrollHorizontally(to: size.width)
    view.wrapsLines = true
    await settle(content, shaping: shapingQueue)
    #expect(view.viewport?.topByte ?? 0 > 0)
    view.setFrameSize(NSSize(width: 75 + scrollers.reservedWidth, height: size.height))
    await settle(content, shaping: shapingQueue)
    #expect(view.selection == VirtualTextSelection(anchor: 2, head: 6))
    #expect(view.horizontalScroller.isHidden)
    #expect(view.viewport?.visibleRows.first??.text != "abcdefghi")
    view.wrapsLines = false
    await settle(content, shaping: shapingQueue)
    #expect(view.horizontalOffset > 0)
    view.wrapsLines = true
    await settle(content, shaping: shapingQueue)
    view.move(.rowEnd, extending: false)
    #expect(view.isCaretAtRowEnd)
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    #expect(!view.isCaretAtRowEnd)
    view.wrapsLines = false
    content.hasSynchronousRowPositions = false
    view.viewport?.move { $0.setKnobValue(0.5) }
    let expected = (view.viewport?.scroll.topRow ?? 0) * InMemoryVirtualText.bytesPerRow
    view.wrapsLines = true
    await settle(content, shaping: shapingQueue)
    #expect(expected > 0 && view.viewport?.topByte == expected)
}

@Test @MainActor func wrappedScrollingContinuesAcrossLoadedWindows() async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in "abcdefghi" }
    let view = await shown(content)
    view.setFrameSize(NSSize(width: 90, height: size.height))
    view.wrapsLines = true
    await settle(content, shaping: shapingQueue)
    let start = view.viewport?.scroll.anchoredStart ?? 0
    for _ in 0..<8 {
        view.viewport?.move { $0.scroll(by: view.rowHeight * 5) }
        await settle(content, shaping: shapingQueue)
    }
    let after = view.viewport?.scroll.anchoredStart ?? 0
    #expect(after > start)
    for _ in 0..<8 {
        view.viewport?.move { $0.scroll(by: -view.rowHeight * 5) }
        await settle(content, shaping: shapingQueue)
    }
    #expect(view.viewport?.scroll.anchoredStart == start)
}

@Test @MainActor func overlayStyleSwitchesLiveAndUpdatesWrappedWidth() async {
    let center = NotificationCenter()
    @MainActor final class StyleBox { var style: NSScroller.Style = .legacy }
    let box = StyleBox()
    let scrollers = VirtualScrollers(
        notificationCenter: center, styleProvider: { box.style }, animateTransitions: false)
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content, scrollers: scrollers)
    var reportedWidths: [CGFloat] = []
    view.wraps = true
    view.wrapsLines = true
    view.onTextWidthChange = { reportedWidths.append($0) }

    let legacyThickness = scrollers.scrollerThickness
    let legacyViewportWidth = view.viewportWidth
    let legacyHeight = view.textRect.height

    box.style = .overlay
    center.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)

    #expect(view.viewportWidth == legacyViewportWidth + legacyThickness)
    #expect(view.textRect.height == legacyHeight)
    let expectedOverlayWrap = CGFloat(view.viewportWidth - view.inset.left - view.inset.right)
    #expect(reportedWidths.last == expectedOverlayWrap)
    #expect(view.viewport?.wrapWidth == expectedOverlayWrap)
    #expect(view.scroller.alphaValue == 0)

    box.style = .legacy
    center.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)

    #expect(view.viewportWidth == legacyViewportWidth)
    #expect(view.scroller.alphaValue == 1)
}

@Test @MainActor func overlayScrollersRevealOnWheelAndHoverAndAutoHide() async throws {
    final class PendingTimer: Sendable {
        let cancelled = Mutex(false)
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    }
    @MainActor final class TimerStore { var items: [PendingTimer] = [] }
    let timers = TimerStore()
    let scrollers = VirtualScrollers(
        styleProvider: { .overlay },
        animateTransitions: false,
        scheduleTimer: { _, action in
            let item = PendingTimer(action)
            timers.items.append(item)
            return { item.cancelled.withLock { $0 = true } }
        }
    )
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content, scrollers: scrollers)
    let hitPoint = NSPoint(x: view.scroller.frame.midX, y: view.scroller.frame.midY)

    #expect(view.scroller.alphaValue == 0)
    #expect(view.hitTest(hitPoint) === view)

    try wheel(view, y: -wheelPixels)
    #expect(scrollers.vertical.isOverlayVisible)
    #expect(view.scroller.alphaValue == 1)
    #expect(view.hitTest(hitPoint) === view.scroller)

    for item in timers.items where !item.cancelled.withLock({ $0 }) { item.action() }
    timers.items.removeAll()

    #expect(!scrollers.vertical.isOverlayVisible)
    #expect(view.scroller.alphaValue == 0)
    #expect(view.hitTest(hitPoint) === view)

    scrollers.setHovered(true, for: .vertical)
    #expect(scrollers.vertical.isOverlayVisible)
    #expect(view.scroller.alphaValue == 1)
    scrollers.setHovered(false, for: .vertical)
    for item in timers.items where !item.cancelled.withLock({ $0 }) { item.action() }
    #expect(!scrollers.vertical.isOverlayVisible)

    scrollers.setHovered(true, for: .vertical)
    #expect(scrollers.vertical.isHovered)
    view.isHidden = true
    #expect(!scrollers.vertical.isHovered)
    #expect(!scrollers.vertical.isOverlayVisible)
    #expect(view.scroller.alphaValue == 0)
}
