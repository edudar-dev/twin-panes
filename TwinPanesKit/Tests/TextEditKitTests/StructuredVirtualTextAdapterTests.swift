import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

private let viewSize = NSSize(width: 600, height: 300)
private let shapingQueue = DispatchQueue(label: "StructuredVirtualTextAdapterTests.shaping")

/// A byte of the UTF-16 text some 500 characters in, well past the first screenful.
private let farColumnByte: UInt64 = 1_000

/// Bounds `settle(until:)`. Showing, relocating, loading and shaping rows hand off between
/// the adapter queue, the main queue and the shaping queue about six times, and each round
/// of `settle(until:)` carries every pending stage across at least one of them.
private let settleRoundLimit = 50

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

    /// Runs rounds through the adapter queue and the shaping queue, each back to the main
    /// queue, until `condition` holds. A round finishes what the last one started, so this
    /// waits on the state under test rather than on a guessed number of hand-offs; it
    /// returns without it if the state is never reached, for the caller's `#expect` to report.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<settleRoundLimit where !condition() {
            await drain()
            shapingQueue.sync {}
            await drain()
        }
    }

    private func visibleTexts(_ adapter: StructuredVirtualTextAdapter) -> [String] {
        (adapter.textView.viewport?.visibleRows ?? []).compactMap { $0?.text }
    }

    @Test func aFollowedViewScrolledAwayHoldsUntilScrolledBack() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        let lines = { (count: Int) in
            StructuredDocument(text: (0..<count).map { "line \($0)\n" }.joined())
        }
        adapter.follow(lines(100), jumping: true)
        await settle { visibleTexts(adapter).contains("line 99\n") }
        #expect(visibleTexts(adapter).contains("line 99\n"))

        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        await settle()
        let top = view.viewport?.topByte
        adapter.follow(lines(120), jumping: false)
        await settle()
        #expect(view.viewport?.topByte == top)
        #expect(!view.isAtTextEnd)

        view.scrollToTextEnd()
        view.onUserNavigation?()
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
    }

    @Test func enlargingAPausedViewUntilTheEndShowsResumesFollowing() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(0..<30), jumping: true)
        await settle { visibleTexts(adapter).contains("line 29\n") }
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        await settle()
        #expect(!adapter.scrollToEndButton.isHidden)

        view.setFrameSize(NSSize(width: viewSize.width, height: 900))
        await settle()

        #expect(adapter.scrollToEndButton.isHidden)
    }

    @Test func theDotsTakeANewThemeColorAtOnce() {
        let view = makeAdapter().textView
        let indigo = EditorColors(theme: .indigo, overrides: EditorColorOverrides())
        view.colors = indigo
        #expect(view.waitingDots.color == indigo.gutterText)
    }

    @Test func theButtonShowsTheHeldTextAtItsEnd() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(0..<100), jumping: true)
        await settle { visibleTexts(adapter).contains("line 99\n") }
        #expect(adapter.scrollToEndButton.isHidden)

        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        await settle()
        #expect(!adapter.scrollToEndButton.isHidden)
        expectAtBottom(adapter.scrollToEndButton, of: adapter.view)
        adapter.follow(numbered(0..<120), jumping: false)

        adapter.scrollToEndButton.performClick(nil)
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
        #expect(adapter.scrollToEndButton.isHidden)

        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        await settle()
        adapter.show(numbered(0..<100))
        #expect(adapter.scrollToEndButton.isHidden)
    }

    @Test(arguments: [3, 100])
    func theDotsSitUnderTheLastRowWhileFollowingAtTheEnd(_ count: Int) async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(0..<count), jumping: true)
        await settle { visibleTexts(adapter).contains("line \(count - 1)\n") }
        let dots = view.waitingDots
        #expect(!dots.isHidden && view.bounds.contains(dots.frame))
        let rows = view.viewport?.visibleRows.count ?? 0
        #expect(dots.frame.minY >= min(view.rowTop(rows), view.bounds.height - dots.frame.height))

        if count == 100 {
            view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
            view.onUserNavigation?()
            await settle()
            #expect(dots.isHidden)
        }
        adapter.show(numbered(0..<count))
        #expect(dots.isHidden)
    }

    @Test func appendedRowsAreMarkedUntilTheViewIsShownAfresh() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        view.newRows.isAttended = { _ in false }
        adapter.follow(numbered(0..<3), jumping: true)
        await settle { visibleTexts(adapter).contains("line 2\n") }
        #expect(view.newRows.overlay.tintLayers.isEmpty)

        adapter.follow(numbered(0..<5), jumping: false)
        await settle { visibleTexts(adapter).contains("line 4\n") }
        let tint = view.newRows.overlay.tintLayers.first?.frame
        #expect(tint?.minY == CGFloat(view.rowTop(3)))
        #expect(tint?.height == CGFloat(2 * view.rowHeight))
        #expect(view.newRows.overlay.separatorLayers.count == 1)

        adapter.show(numbered(0..<5))
        #expect(view.newRows.overlay.tintLayers.isEmpty)
    }

    @Test func followingAfterShowingMarksNothing() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        view.newRows.isAttended = { _ in false }
        adapter.show(numbered(0..<5), wrapping: false)
        await settle { visibleTexts(adapter).contains("line 4\n") }

        adapter.follow(numbered(0..<8), jumping: true)
        await settle { visibleTexts(adapter).contains("line 7\n") }

        #expect(view.newRows.overlay.tintLayers.isEmpty)
    }

    @Test func aLeadingLineBreakDoesNotMarkTheRowBeforeIt() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        view.newRows.isAttended = { _ in false }
        adapter.follow(StructuredDocument(text: "one\ntwo"), jumping: true)
        await settle { visibleTexts(adapter).contains("two") }

        adapter.follow(StructuredDocument(text: "one\ntwo\nthree"), jumping: false)
        await settle { visibleTexts(adapter).contains("three") }

        #expect(view.newRows.overlay.tintLayers.map(\.frame.minY) == [CGFloat(view.rowTop(2))])
        #expect(view.newRows.overlay.separatorLayers.map(\.frame.minY) == [CGFloat(view.rowTop(2))])
    }

    private func numbered(_ numbers: Range<Int>) -> StructuredDocument {
        StructuredDocument(text: numbers.map { "line \($0)\n" }.joined())
    }

    @Test(arguments: [false, true])
    func aResizedFollowedViewKeepsFollowing(wrapping: Bool) async {
        let adapter = makeAdapter()
        adapter.setWrapping(wrapping)
        adapter.follow(numbered(0..<100), jumping: true)
        await settle { visibleTexts(adapter).contains("line 99\n") }

        adapter.view.setFrameSize(NSSize(width: 200, height: viewSize.height - 100))
        await settle()
        #expect(adapter.textView.isAtTextEnd)
        adapter.follow(numbered(0..<120), jumping: false)
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
    }

    @Test func scrollingUpWhileATailIsPreparedKeepsThePlace() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(0..<100), jumping: true)
        await settle { visibleTexts(adapter).contains("line 99\n") }

        adapter.follow(numbered(0..<120), jumping: false)
        // Prepared and waiting for the main actor, so it runs before anything the scroll
        // queues: the ordering that loses the place if the scroll isn't seen at once.
        queue.sync {}
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        let top = view.viewport?.topByte
        await settle()

        #expect(view.viewport?.topByte == top)
        #expect(!view.isAtTextEnd)
    }

    @Test func scrollingUpDuringASlideKeepsTheVisibleTextUntilResuming() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        let tail = { (lines: Range<Int>) in
            StructuredDocument(text: self.numbered(lines).text, isTruncated: true)
        }
        adapter.follow(tail(100..<200), jumping: true)
        await settle { visibleTexts(adapter).contains("line 199\n") }
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        await settle()
        let rows = visibleTexts(adapter)
        #expect(!rows.isEmpty)
        view.scrollToTextEnd()
        await settle()

        view.select(0..<6)
        adapter.follow(tail(110..<210), jumping: false)
        queue.sync {}
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        await settle { visibleTexts(adapter).count == rows.count }
        #expect(visibleTexts(adapter) == rows)
        #expect(view.selectedBytes == 0..<6)

        adapter.scrollToEndButton.performClick(nil)
        await settle { visibleTexts(adapter).contains("line 209\n") }
        #expect(visibleTexts(adapter).contains("line 209\n"))
        #expect(view.selectedBytes.isEmpty)
    }

    @Test func aSlidePreservesThePartialTopRow() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(100..<200), jumping: true)
        await settle { visibleTexts(adapter).contains("line 199\n") }
        adapter.follow(numbered(110..<210), jumping: false)
        queue.sync {}
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2 - view.rowHeight / 2) }
        view.onUserNavigation?()
        let inset = view.viewport?.scroll.topRowInset
        #expect(inset != 0)
        await settle()
        await settle()
        #expect(view.viewport?.scroll.topRowInset == inset)
    }

    @Test func firstFollowClearsASelectionOnDisplacedText() async {
        let adapter = makeAdapter()
        adapter.show(numbered(0..<100))
        await settle()
        adapter.textView.select(0..<6)
        adapter.follow(numbered(10..<110), jumping: true)
        await settle { visibleTexts(adapter).contains("line 109\n") }
        #expect(adapter.textView.selectedBytes.isEmpty)
    }

    @Test func aNewerTailWinsWhileTheSlideIsWaitingToDisplay() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(100..<200), jumping: true)
        await settle { visibleTexts(adapter).contains("line 199\n") }
        adapter.follow(numbered(110..<210), jumping: false)
        queue.sync {}
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        adapter.follow(numbered(120..<220), jumping: false)
        await settle()
        adapter.scrollToEndButton.performClick(nil)
        await settle { visibleTexts(adapter).contains("line 219\n") }
        #expect(visibleTexts(adapter).contains("line 219\n"))
    }

    @Test(arguments: [false, true])
    func wrappingDuringASlideHonorsNavigation(resumeDuringReflow: Bool) async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(100..<200), jumping: true)
        await settle { visibleTexts(adapter).contains("line 199\n") }
        queue.suspend()
        adapter.follow(numbered(110..<210), jumping: false)
        if !resumeDuringReflow { adapter.setWrapping(true) }
        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        if resumeDuringReflow {
            await withCheckedContinuation { done in
                DispatchQueue.main.async { done.resume() }
            }
            adapter.setWrapping(true)
            queue.resume()
            adapter.scrollToEndButton.performClick(nil)
        } else {
            queue.resume()
            await settle { view.wraps }
            #expect(view.wraps)
            #expect(!view.isAtTextEnd)
            adapter.scrollToEndButton.performClick(nil)
        }
        await settle { visibleTexts(adapter).contains("line 209\n") }
        #expect(view.wraps)
        #expect(visibleTexts(adapter).contains("line 209\n"))
    }

    @Test func aTailArrivingBeforeTheScrollIsSeenKeepsThePlace() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.follow(numbered(0..<100), jumping: true)
        await settle { visibleTexts(adapter).contains("line 99\n") }

        view.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        view.onUserNavigation?()
        let top = view.viewport?.topByte
        adapter.follow(numbered(0..<120), jumping: false)
        await settle()

        #expect(view.viewport?.topByte == top)
        #expect(!view.isAtTextEnd)
    }

    /// Such as Select All, which leaves the view where it is.
    @Test func actingBeforeTheFirstJumpLandsKeepsFollowing() async {
        let adapter = makeAdapter()
        adapter.show(numbered(0..<100))
        await settle()
        adapter.follow(numbered(0..<100), jumping: true)
        adapter.textView.onUserNavigation?()
        await settle()
        adapter.follow(numbered(0..<120), jumping: false)
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
    }

    @Test func aChangeAfterNavigationWithoutMovementDuringTheFirstJumpIsShown() async {
        let adapter = makeAdapter()
        adapter.show(numbered(0..<100))
        await settle()
        adapter.follow(numbered(0..<100), jumping: true)
        adapter.textView.onUserNavigation?()
        adapter.follow(numbered(0..<120), jumping: false)
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
    }

    @Test func aChangeBeforeTheFirstJumpLandsIsShown() async {
        let adapter = makeAdapter()
        adapter.show(numbered(0..<100))
        await settle()
        adapter.follow(numbered(0..<100), jumping: true)
        adapter.follow(numbered(0..<120), jumping: false)
        await settle { visibleTexts(adapter).contains("line 119\n") }
        #expect(visibleTexts(adapter).contains("line 119\n"))
    }

    @Test func aSelectionIsKeptByAppendsAndDroppedWhenTheTextSlides() async {
        let adapter = makeAdapter()
        adapter.follow(numbered(0..<100), jumping: true)
        await settle()
        adapter.textView.select(0..<6)
        adapter.follow(numbered(0..<101), jumping: false)
        await settle()
        #expect(adapter.textView.selectedBytes == 0..<6)

        adapter.follow(numbered(1..<102), jumping: false)
        await settle()
        #expect(adapter.textView.selectedBytes.isEmpty)
    }

    @Test func aShownDocumentAppearsOnExactRowsWithItsColors() async {
        let adapter = makeAdapter()
        let token = SyntaxToken(range: NSRange(location: 0, length: 3), kind: .key)
        adapter.show(StructuredDocument(text: "key: 1\nnext\n", tokens: [token]))
        let shown = ["key: 1\n", "next\n", ""]
        await settle { visibleTexts(adapter) == shown }
        #expect(visibleTexts(adapter) == shown)
        let first = adapter.textView.viewport?.visibleRows.first.flatMap(\.self)
        #expect(first?.label == .continuation)
        #expect(first?.spans == [VirtualTextSpan(units: 0..<3, role: .syntax(.key))])
    }

    @Test func wrappedDocumentsFitTheViewport() async {
        let adapter = makeAdapter()
        let text = String(repeating: "word ", count: 100)
        adapter.show(StructuredDocument(text: text), wrapping: true)
        let visibleRows = { (adapter.textView.viewport?.visibleRows ?? []).compactMap { $0 } }
        await settle { visibleRows().count > 1 }
        let rows = visibleRows()
        #expect(rows.count > 1)
        #expect(rows.first?.text.utf16.count ?? 0 < text.utf16.count)
    }

    @Test func resizingRewrapsWithoutLosingSelection() async throws {
        let adapter = makeAdapter()
        adapter.show(
            StructuredDocument(text: String(repeating: "word ", count: 300)), wrapping: true)
        let firstRowLength = {
            adapter.textView.viewport?.visibleRows.first.flatMap { $0 }?.text.count
        }
        await settle { firstRowLength() != nil }
        let original = try #require(firstRowLength())
        adapter.textView.select(4..<12)
        adapter.view.setFrameSize(NSSize(width: 200, height: viewSize.height))
        await settle { firstRowLength().map { $0 < original } ?? false }
        let resized = try #require(firstRowLength())
        #expect(resized < original)
        #expect(adapter.textView.selectedBytes == 4..<12)
    }

    @Test func wrappingRoundTripKeepsTheVisibleColumn() async {
        let adapter = makeAdapter()
        let view = adapter.textView
        adapter.show(StructuredDocument(text: String(repeating: "word ", count: 300)))
        // The scroller is enabled once the shaped rows are wider than the view.
        await settle { view.horizontalScroller.isEnabled }
        view.scrollHorizontally(to: viewSize.width * 3)
        #expect(view.horizontalOffset > viewSize.width)
        adapter.setWrapping(true)
        await settle { view.viewport?.topByte ?? 0 > 0 }
        #expect(view.viewport?.topByte ?? 0 > 0)
        adapter.setWrapping(false)
        await settle { view.horizontalOffset > viewSize.width }
        #expect(view.horizontalOffset > viewSize.width)
    }

    @Test func revealingAColumnCountsARowShapedSinceTheLastLayout() async throws {
        // Rows reach the view while shaping is held, so the layout saw no widths; then the
        // row's line lands in the cache, as it does on the shaping queue between a layout
        // and the reveal that follows it.
        let held = DispatchQueue(label: "StructuredVirtualTextAdapterTests.held")
        held.suspend()
        defer { held.resume() }
        let adapter = StructuredVirtualTextAdapter(queue: queue, shapingQueue: held)
        adapter.view.frame = NSRect(origin: .zero, size: viewSize)
        let view = adapter.textView
        adapter.show(StructuredDocument(text: String(repeating: "word ", count: 300)))
        await settle { view.viewport?.loadedRows.isEmpty == false }
        let row = try #require(view.viewport?.loadedRows.first)
        view.viewport?.lines.insert(ShapedTextLine(row, font: view.font), for: row.id)
        view.pendingRevealByte = farColumnByte
        view.revealPendingColumn()
        #expect(view.horizontalOffset > viewSize.width)
    }

    @Test(arguments: ["e\u{301}", "👩‍💻"])
    func prettyKeepsComposedCharactersAcrossFragmentCuts(character: String) async throws {
        let adapter = makeAdapter()
        let prefix = String(repeating: "a", count: 2047)
        adapter.show(StructuredDocument(text: prefix + character + "end"))
        await settle { visibleTexts(adapter).count >= 2 }
        let rows = visibleTexts(adapter)
        #expect(rows.count >= 2)
        #expect(rows.first == prefix)
        #expect(rows.dropFirst().first?.hasPrefix(character) == true)
    }

    @Test func doubleClickCopiesAWordAcrossWrappedRows() async throws {
        let adapter = makeAdapter()
        adapter.view.setFrameSize(NSSize(width: 200, height: viewSize.height))
        let word = String(repeating: "a", count: 100)
        adapter.show(StructuredDocument(text: word), wrapping: true)
        let secondRow = { adapter.textView.viewport?.visibleRows.row(1) }
        let secondLine = {
            secondRow().flatMap { adapter.textView.viewport?.lines.line(for: $0.id) }
        }
        await settle { secondLine() != nil }
        #expect(secondRow() != nil)
        let line = try #require(secondLine())
        let point = CGPoint(
            x: adapter.textView.textRect.minX + adapter.textView.inset.left
                + line.caretX(forUnit: 2),
            y: adapter.textView.rowTop(1) + adapter.textView.rowHeight / 2)
        adapter.textView.pasteboard = NSPasteboard.withUniqueName()
        defer { adapter.textView.pasteboard.releaseGlobally() }
        adapter.textView.pointerDown(at: point, clickCount: 2, extendsSelection: false)
        adapter.textView.copy(nil)
        await settle { adapter.textView.pasteboard.string(forType: .string) != nil }
        #expect(adapter.textView.pasteboard.string(forType: .string) == word)
    }

    @Test func structuredCopyLimitMatchesTheDocumentExtent() async {
        let adapter = makeAdapter()
        let text = "structured preview"
        adapter.show(StructuredDocument(text: text))
        await settle()
        #expect(adapter.textView.copyLimit == UInt64(text.utf16.count * 2))
    }

    @Test func keyboardWordSelectionCrossesWrappedRowsInBothDirections() async {
        let adapter = makeAdapter()
        adapter.view.setFrameSize(NSSize(width: 200, height: viewSize.height))
        let word = String(repeating: "a", count: 100)
        adapter.show(StructuredDocument(text: word), wrapping: true)
        await settle()
        adapter.textView.move(.wordRight, extending: true)
        #expect(adapter.textView.selectedBytes == 0..<200)
        adapter.textView.selection = .caret(at: 200)
        adapter.textView.move(.wordLeft, extending: true)
        #expect(adapter.textView.selectedBytes == 0..<200)
    }

    @Test func anotherDocumentReplacesTheOneShown() async {
        let adapter = makeAdapter()
        adapter.show(StructuredDocument(text: "first"))
        await settle { visibleTexts(adapter) == ["first"] }
        adapter.show(StructuredDocument(text: "second"))
        #expect(adapter.textView.content == nil)
        await settle { visibleTexts(adapter) == ["second"] }
        #expect(visibleTexts(adapter) == ["second"])
    }

    @Test func showingNothingClearsTheSurface() async {
        let adapter = makeAdapter()
        adapter.show(StructuredDocument(text: "first"))
        await settle { visibleTexts(adapter) == ["first"] }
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
