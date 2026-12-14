import AppKit
import Testing

@testable import TextEditKit

private let fontSize: CGFloat = 13
private let rowHeight = 16.0
private let rowsInView = 10
private let viewHeight = Double(rowsInView) * rowHeight
private let rows: UInt64 = 1000
private let farRow: UInt64 = 500
private let shapingQueue = DispatchQueue(label: "viewport test shaping")

@MainActor
private func viewport(_ content: InMemoryVirtualText) -> VirtualTextViewport {
    let viewport = VirtualTextViewport(
        content: content, font: .monospacedSystemFont(ofSize: fontSize, weight: .regular),
        rowHeight: rowHeight, shapingQueue: shapingQueue)
    viewport.move { $0.setViewHeight(viewHeight) }
    return viewport
}

@MainActor
private func texts(_ viewport: VirtualTextViewport) -> [String?] {
    viewport.visibleRows.map { $0?.text }
}

private func named(_ numbers: Range<Int>) -> [String] { numbers.map { "row \($0)" } }

@Test @MainActor func openingShowsTheStartOnceItArrivesThoughNothingIsIndexed() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = viewport(content)
    #expect(content.requests == [.around(0)])
    #expect(viewport.visibleRows.compactMap(\.self).isEmpty)

    content.answerAll()

    #expect(texts(viewport) == named(0..<rowsInView))
    #expect(viewport.loadedRows.count > rowsInView)
}

@Test @MainActor func anIndexedTextOpensOnExactRows() {
    let content = InMemoryVirtualText(rowCount: rows)
    let viewport = viewport(content)
    #expect(viewport.scroll.topRow == 0)

    content.answerAll()

    #expect(texts(viewport) == named(0..<rowsInView))
    #expect(viewport.visibleRows.first??.label == .line(1))
    #expect(!content.requests.contains(.around(0)))
}

/// Past the frontier of a text nothing of which is indexed, with the rows there shown.
@MainActor
private func jumped(in content: InMemoryVirtualText) -> VirtualTextViewport {
    let viewport = viewport(content)
    viewport.move { $0.jump(toByte: farRow * InMemoryVirtualText.bytesPerRow) }
    content.answerAll()
    return viewport
}

@Test @MainActor func lockingInKeepsTheRowsOnScreenThroughoutTheLookups() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = jumped(in: content)
    let shown = named(Int(farRow)..<Int(farRow) + rowsInView)

    content.index(rows: rows)

    while content.isWaiting {
        #expect(texts(viewport) == shown)
        content.answerNext()
    }
    #expect(viewport.scroll.topRow == farRow)
    #expect(texts(viewport) == shown)
}

@Test @MainActor func lockingInIsTriedAgainOnlyOnceMoreIsIndexed() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = jumped(in: content)

    content.index(rows: farRow + 1)
    content.answerAll()
    #expect(viewport.scroll.topRow == nil)
    content.index(rows: farRow + UInt64(rowsInView))
    content.answerAll()

    #expect(viewport.scroll.topRow == farRow)
}

@Test @MainActor func aRowTheViewWasAnchoredInsideIsAskedForFromThatByte() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    content.bytesIntoExactRow = 4
    let viewport = jumped(in: content)
    let top = VirtualTextRowPosition(
        number: farRow, start: farRow * InMemoryVirtualText.bytesPerRow)

    content.index(rows: rows)
    content.answerAll()

    guard case .rows(_, let pinned) = content.requests.last else {
        Issue.record("The last request was not for exact rows")
        return
    }
    #expect(pinned == top)
    #expect(viewport.scroll.anchoredStart == top.start)
}

@Test @MainActor func rowsOfAnAbandonedJumpAreNotShown() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = viewport(content)
    content.answerAll()
    let atStart = viewport.loadedRows
    viewport.move { $0.jump(toByte: farRow * InMemoryVirtualText.bytesPerRow) }
    viewport.move { $0.jump(toByte: 2 * farRow * InMemoryVirtualText.bytesPerRow - 1) }

    content.answerNext()

    #expect(viewport.loadedRows == atStart)
    #expect(viewport.visibleRows.isEmpty)
}

@Test @MainActor func loadedRowsAreShapedAndThenAnnounced() async {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = viewport(content)
    content.answerNext()
    var changes = 0
    viewport.onChange = { changes += 1 }

    shapingQueue.sync {}
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }

    #expect(changes == 1)
    #expect(viewport.loadedRows.allSatisfy { viewport.lines.line(for: $0.id) != nil })
}

@Test @MainActor func scrollingWithinTheMarginAsksForNothing() {
    let content = InMemoryVirtualText(rowCount: rows)
    let viewport = viewport(content)
    content.answerAll()
    let asked = content.requests

    viewport.move { $0.scroll(by: rowHeight) }

    #expect(content.requests == asked)
    #expect(texts(viewport) == named(1..<rowsInView + 1))
}

@Test @MainActor func onlyOneRequestWaitsAndTheLatestPositionFollowsIt() {
    let content = InMemoryVirtualText(rowCount: rows)
    let viewport = viewport(content)
    content.answerAll()
    let asked = content.requests.count

    viewport.move { $0.scroll(by: 100 * rowHeight) }
    viewport.move { $0.scroll(by: 100 * rowHeight) }
    #expect(content.requests.count == asked + 1)
    content.answerNext()

    #expect(viewport.visibleRows.compactMap(\.self).isEmpty)
    content.answerAll()
    #expect(texts(viewport) == named(200..<200 + rowsInView))
}

@Test @MainActor func aFailedReadIsReportedAndRepeatedOnlyOnceTheViewHeightChanges() {
    let content = InMemoryVirtualText(rowCount: rows)
    content.failure = CocoaError(.fileReadUnknown)
    let viewport = viewport(content)
    var failures = 0
    viewport.onReadFailure = { _ in failures += 1 }

    content.answerNext()
    viewport.move { _ in }
    #expect(failures == 1)
    #expect(!content.isWaiting)
    content.failure = nil
    // As many rows are in view, so it is the same request again.
    viewport.move { $0.setViewHeight(viewHeight - rowHeight / 2) }
    content.answerAll()

    #expect(texts(viewport) == named(0..<rowsInView))
}

@Test @MainActor func aShortAnswerIsAskedAgainOnlyOnceMoreIsIndexed() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    content.answersShort = true
    let viewport = viewport(content)
    content.answerNext()
    viewport.move { _ in }
    #expect(!content.isWaiting)
    content.answersShort = false

    content.index(rows: rows)
    content.answerAll()

    #expect(texts(viewport) == named(0..<rowsInView))
}

@Test(arguments: [rows, 0])
@MainActor func newHighlightsReplaceTheShownRowsWithoutBlankingThem(indexed: UInt64) {
    let content = InMemoryVirtualText(rowCount: rows, indexed: indexed)
    let viewport = viewport(content)
    content.answerAll()

    content.highlight([0..<1])
    #expect(texts(viewport) == named(0..<rowsInView))
    content.answerAll()

    #expect(viewport.visibleRows.allSatisfy { $0?.highlights == [0..<1] })
    #expect(!content.isWaiting)
}

@Test @MainActor func highlightsChangedDuringARequestAreAskedForAfterIt() {
    let content = InMemoryVirtualText(rowCount: rows)
    let viewport = viewport(content)
    content.answerAll()
    content.highlight([0..<1])
    let asked = content.requests.count

    content.highlight([1..<2])
    #expect(content.requests.count == asked)
    content.answerNext()
    #expect(content.requests.count == asked + 1)
    content.answerAll()

    #expect(viewport.visibleRows.first??.highlights == [1..<2])
}

@Test @MainActor func highlightsBeforeAnythingIsShownAskForNothing() {
    let content = InMemoryVirtualText(rowCount: rows)
    let viewport = VirtualTextViewport(
        content: content, font: .monospacedSystemFont(ofSize: fontSize, weight: .regular),
        rowHeight: rowHeight, shapingQueue: shapingQueue)

    content.highlight([0..<1])

    #expect(content.requests.isEmpty)
    #expect(viewport.loadedRows.isEmpty)
}

@Test @MainActor func anAnswerForAReleasedViewportAsksForNothingMore() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    var released: VirtualTextViewport? = viewport(content)
    weak var weakViewport: VirtualTextViewport?
    weakViewport = released

    released = nil
    content.answerAll()

    #expect(weakViewport == nil)
    #expect(content.requests == [.around(0)])
}

@Test @MainActor func wrappedViewportShowsFragmentsAndKeepsByteAnchor() async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in "abcdefghi" }
    let viewport = viewport(content)
    content.answerAll()
    viewport.setWrapWidth(20)
    content.answerAll()
    shapingQueue.sync {}
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    #expect(viewport.visibleRows.compactMap(\.self).count > 1)
    #expect(viewport.visibleRows.compactMap(\.self).first?.text != "abcdefghi")
    #expect(viewport.scroll.anchoredStart == 0)
}
