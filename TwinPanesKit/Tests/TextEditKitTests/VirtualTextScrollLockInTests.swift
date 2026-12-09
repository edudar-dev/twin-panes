import Testing

@testable import TextEditKit

private let rowHeight = 16.0
private let viewHeight = 160.0
private let bytesPerRow: UInt64 = 10
private let rows: UInt64 = 1000
private let indexedRows: UInt64 = 100
private let textEnd = rows * bytesPerRow
/// A row well past the indexed ones, and where it starts.
private let farRow: UInt64 = 500
private let farByte = farRow * bytesPerRow

private func extent(indexed: UInt64) -> VirtualTextExtent {
    VirtualTextExtent(
        rowCount: indexed, textBytes: 0..<textEnd, indexedEnd: indexed * bytesPerRow,
        isComplete: indexed == rows, lineCount: max(1, indexed))
}

private func partlyIndexed() -> VirtualTextScrollState {
    VirtualTextScrollState(
        extent: extent(indexed: indexedRows), rowHeight: rowHeight, viewHeight: viewHeight)
}

private func window(_ numbers: Range<UInt64>, from start: UInt64 = 0) -> VirtualTextRowWindow {
    VirtualTextRowWindow(
        rowStarts: numbers.map { $0 * bytesPerRow + start },
        end: min(textEnd, numbers.upperBound * bytesPerRow + start))
}

/// Jumped past the frontier, with the rows around the target cut.
private func jumped() -> VirtualTextScrollState {
    var state = partlyIndexed()
    state.jump(toByte: farByte)
    state.load(window(farRow - 20..<farRow + 40))
    return state
}

@Test func draggingTheKnobWithinTheIndexedRowsStaysExact() {
    var state = partlyIndexed()

    state.setKnobValue(0.05)

    #expect(state.topRow == 49)
}

@Test func draggingTheKnobPastTheFrontierAnchorsTheProportionalByte() {
    var state = partlyIndexed()

    state.setKnobValue(0.5)

    #expect(state.anchor == .byte(textEnd / 2, inset: 0))
    #expect(state.topRow == nil)
    #expect(state.knobValue == 0.5)
}

@Test func loadedRowsPutTheTopAtTheStartOfTheRowHoldingTheTarget() {
    var state = partlyIndexed()
    state.jump(toByte: farByte + 3)

    state.load(window(farRow - 20..<farRow + 40))

    #expect(state.anchor == .byte(farByte, inset: 0))
}

@Test func rowsOfAnEarlierJumpAreIgnored() {
    var state = partlyIndexed()
    state.jump(toByte: farByte)

    state.load(window(200..<240))

    #expect(state.anchor == .byte(farByte, inset: 0))
    #expect(state.byteToLock == nil)
}

@Test func rowsNotCutAtTheShownTopDoNotMoveIt() {
    var state = jumped()

    state.load(window(farRow - 20..<farRow + 40, from: 5))

    #expect(state == jumped())
}

@Test func scrollingPastTheFrontierMovesBetweenTheLoadedRows() {
    var state = jumped()

    state.scroll(by: -2.5 * rowHeight)

    #expect(state.anchor == .byte((farRow - 3) * bytesPerRow, inset: rowHeight / 2))
}

@Test func jumpingToTheEndShowsAViewOfLastRows() {
    var state = partlyIndexed()
    state.setKnobValue(1)

    state.load(window(rows - 20..<rows))

    #expect(state.anchor == .byte((rows - 10) * bytesPerRow, inset: 0))
    #expect(state.knobValue == 1)
}

@Test func theByteAnchorCanBeLockedOnlyOnceIndexed() {
    var state = jumped()
    #expect(state.byteToLock == nil)

    state.update(extent(indexed: farRow + 20))

    #expect(state.byteToLock == farByte)
}

@Test func lockingInKeepsTheSameRowAndInsetOnTop() {
    var state = jumped()
    state.scroll(by: rowHeight / 4)
    state.update(extent(indexed: farRow + 20))

    state.lockIn(farByte, row: farRow, rowStart: farByte)

    #expect(state.topRow == farRow)
    #expect(state.topRowInset == rowHeight / 4)
    #expect(state.anchoredStart == nil)
}

@Test func lockingInWaitsForAViewOfRowsAfterTheAnchor() {
    var state = jumped()
    state.update(extent(indexed: farRow + 5))

    state.lockIn(farByte, row: farRow, rowStart: farByte)

    #expect(state.anchor == .byte(farByte, inset: 0))
}

@Test func lockingInAByteTheViewHasLeftDoesNothing() {
    var state = jumped()
    state.update(extent(indexed: farRow + 20))
    state.scroll(by: rowHeight)

    state.lockIn(farByte, row: farRow, rowStart: farByte)

    #expect(state.anchor == .byte(farByte + bytesPerRow, inset: 0))
}

@Test func anAnchorInsideAnExactRowStaysTheTopRowsStart() {
    var state = jumped()
    state.update(extent(indexed: rows))
    state.lockIn(farByte, row: farRow, rowStart: farByte - 4)

    state.scroll(by: rowHeight / 2)

    #expect(state.topRow == farRow)
    #expect(state.anchoredStart == farByte)
}

@Test func scrollingOffTheTopRowLetsGoOfItsPinnedStart() {
    var state = jumped()
    state.update(extent(indexed: rows))
    state.lockIn(farByte, row: farRow, rowStart: farByte - 4)

    state.scroll(by: rowHeight)

    #expect(state.topRow == farRow + 1)
    #expect(state.anchoredStart == nil)
}
