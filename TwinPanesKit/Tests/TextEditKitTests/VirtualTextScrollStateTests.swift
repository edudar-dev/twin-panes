import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private let rowHeight = 16.0
private let viewHeight = 160.0
private let rowsInView = 10
private let bytesPerRow: UInt64 = 10

/// A text of `rows` equal rows of which the first `indexed` have been found.
private func extent(rows: UInt64, indexed: UInt64? = nil) -> VirtualTextExtent {
    let indexed = indexed ?? rows
    return VirtualTextExtent(
        rowCount: indexed, textBytes: 0..<rows * bytesPerRow, indexedEnd: indexed * bytesPerRow,
        isComplete: indexed == rows, lineCount: max(1, indexed))
}

private func state(_ extent: VirtualTextExtent) -> VirtualTextScrollState {
    VirtualTextScrollState(extent: extent, rowHeight: rowHeight, viewHeight: viewHeight)
}

private func index(of text: String, scanningAll: Bool) throws -> SparseLineIndex {
    let file = InMemoryFile(data: Data(text.utf8))
    var scanner = SparseLineScanner(EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
    if scanningAll { try scanner.scanChunk(of: file) }
    return scanner.index
}

@Test func aCompleteIndexGivesEveryRow() throws {
    let extent = VirtualTextExtent(try index(of: "a\nbb\nc", scanningAll: true), textByteCount: 6)

    #expect(
        extent
            == VirtualTextExtent(
                rowCount: 3, textBytes: 0..<6, indexedEnd: 6, isComplete: true, lineCount: 3))
}

@Test func anUnscannedIndexGivesNoRowForItsFrontier() throws {
    let extent = VirtualTextExtent(try index(of: "a\nbb\nc", scanningAll: false), textByteCount: 6)

    #expect(
        extent
            == VirtualTextExtent(
                rowCount: 0, textBytes: 0..<6, indexedEnd: 0, isComplete: false, lineCount: 1))
}

@Test func theRowsOfAPartlyIndexedTextAreEstimatedFromThoseFound() {
    #expect(extent(rows: 1000, indexed: 100).estimatedRowCount == 1000)
}

@Test func scrollingKeepsASubRowInsetAndStopsAtTheEnds() {
    var scrolled = state(extent(rows: 100))

    scrolled.scroll(by: 2.5 * rowHeight)
    #expect(scrolled.topRow == 2)
    #expect(scrolled.topRowInset == rowHeight / 2)
    #expect(scrolled.visibleRows == 2..<2 + UInt64(rowsInView) + 1)

    scrolled.scroll(by: 1000 * rowHeight)
    #expect(scrolled.topRow == 90)
    scrolled.scroll(by: -1000 * rowHeight)
    #expect(scrolled.topRow == 0)
    #expect(scrolled.topRowInset == 0)
}

@Test func aTextShorterThanTheViewDoesNotScroll() {
    var short = state(extent(rows: 3))

    short.scroll(by: rowHeight)

    #expect(short.topRowInset == 0)
    #expect(short.visibleRows == 0..<3)
    #expect(short.knobProportion == 1)
}

@Test func aFourGiBTextOfShortRowsScrollsToItsExactLastRows() {
    let rows: UInt64 = 1 << 32
    var huge = state(extent(rows: rows))

    huge.setKnobValue(1)
    huge.scroll(by: -1)
    huge.scroll(by: 1)

    #expect(huge.visibleRows == rows - UInt64(rowsInView)..<rows)
    #expect(huge.topRowInset == 0)
}

@Test func theKnobStandsForTheWholeTextWhileItIsIndexed() {
    var partial = state(extent(rows: 1000, indexed: 500))

    partial.scroll(by: 99 * rowHeight)

    #expect(partial.knobValue == 0.1)
    #expect(partial.knobProportion == 0.01)
}

@Test func indexingMoreRowsLeavesTheViewWhereItIs() {
    var scrolled = state(extent(rows: 1000, indexed: 100))
    scrolled.scroll(by: 40.5 * rowHeight)

    scrolled.update(extent(rows: 1000))

    #expect(scrolled.topRow == 40)
    #expect(scrolled.topRowInset == rowHeight / 2)
}

@Test func aTallerViewAtTheEndShowsEarlierRows() {
    var scrolled = state(extent(rows: 100))
    scrolled.setKnobValue(1)

    scrolled.setViewHeight(2 * viewHeight)

    #expect(scrolled.topRow == 80)
}

@Test func wrappingUsesBytePositionsEvenWhenTheIndexIsComplete() {
    var scrolled = state(extent(rows: 100))
    scrolled.setWrapping(true, anchoredAt: 200)
    scrolled.load(VirtualTextRowWindow(rowStarts: [200, 205, 210], end: 220))
    #expect(scrolled.byteToLock == nil)
    scrolled.setKnobValue(0.5)
    #expect(scrolled.anchoredStart == 500)
}
