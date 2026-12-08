import AppKit
import Testing

@testable import TextEditKit

private let rowHeight = 16.0
private let rowsInView = 10
private let viewHeight = Double(rowsInView) * rowHeight
private let rows: UInt64 = 1000
private let farRow: UInt64 = 500
private let shapingQueue = DispatchQueue(label: "viewport test shaping")

@MainActor
private func viewport(_ content: InMemoryVirtualText) -> VirtualTextViewport {
    let viewport = VirtualTextViewport(
        content: content, font: .monospacedSystemFont(ofSize: 13, weight: .regular),
        rowHeight: rowHeight, shapingQueue: shapingQueue)
    viewport.move { $0.setViewHeight(viewHeight) }
    return viewport
}

@MainActor
private func texts(_ viewport: VirtualTextViewport) -> [String?] {
    viewport.visibleRows.map { $0?.text }
}

private func named(_ numbers: Range<Int>) -> [String] { numbers.map { "row \($0)" } }

@Test @MainActor func openingAsksForTheStartAndShowsNothingUntilItArrives() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)

    let viewport = viewport(content)

    #expect(content.requests == [.around(0)])
    #expect(viewport.visibleRows.compactMap(\.self).isEmpty)
}

@Test @MainActor func theStartShowsBeforeAnyRowIsIndexed() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = viewport(content)

    content.answerAll()

    #expect(texts(viewport) == named(0..<rowsInView))
    #expect(viewport.loadedRows.count > rowsInView)
}

@Test @MainActor func loadedRowsAreShapedIntoTheCache() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let viewport = viewport(content)

    content.answerAll()
    shapingQueue.sync {}

    #expect(viewport.loadedRows.allSatisfy { viewport.lines.line(for: $0.id) != nil })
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

@Test @MainActor func aFailedReadIsReportedAndNotRepeated() {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    content.failure = CocoaError(.fileReadUnknown)
    let viewport = viewport(content)
    var failures = 0
    viewport.onReadFailure = { _ in failures += 1 }

    content.answerNext()

    #expect(failures == 1)
    #expect(!content.isWaiting)
}
