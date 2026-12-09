import AppKit
import Testing

@testable import TextEditKit

private let fontSize: CGFloat = 13

private func line(_ text: String = "abc") -> ShapedTextLine {
    ShapedTextLine(
        VirtualTextRow(id: 0, text: text, spans: [], label: .pending),
        font: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
}

/// A cache with room for `lineCount` lines like `line()`.
private func cache(holding lineCount: Int) -> ShapedLineCache {
    ShapedLineCache(byteBudget: lineCount * line().byteCost)
}

private func cachedIDs(_ cache: ShapedLineCache, among ids: ClosedRange<UInt64>) -> [UInt64] {
    ids.filter { cache.line(for: $0) != nil }
}

@Test func theCacheReturnsTheLineInsertedForARow() {
    let cache = ShapedLineCache()
    let inserted = line()

    cache.insert(inserted, for: 7)

    #expect(cache.line(for: 7)?.line === inserted.line)
    #expect(cache.line(for: 8) == nil)
}

@Test func theLeastRecentlyUsedLineLeavesWhenTheBudgetIsExceeded() {
    let cache = cache(holding: 2)
    cache.insert(line(), for: 1)
    cache.insert(line(), for: 2)
    _ = cache.line(for: 1)

    cache.insert(line(), for: 3)

    #expect(cachedIDs(cache, among: 1...3) == [1, 3])
}

@Test func insertingARowAgainDoesNotCountItTwice() {
    let cache = cache(holding: 2)
    cache.insert(line(), for: 1)
    cache.insert(line(), for: 2)

    cache.insert(line(), for: 2)

    #expect(cachedIDs(cache, among: 1...2) == [1, 2])
}

@Test func aCostlyLinePushesOutSeveral() {
    let cache = cache(holding: 3)
    for id: UInt64 in 1...3 { cache.insert(line(), for: id) }

    // Costs more than two of the three short lines, and less than all of them.
    let longTextLength = 80
    cache.insert(line(String(repeating: "a", count: longTextLength)), for: 4)

    #expect(cachedIDs(cache, among: 1...4) == [4])
}

@Test func protectedRowsStayThoughTheyExceedTheBudget() {
    let cache = cache(holding: 1)
    cache.protect([1, 2, 3])

    for id: UInt64 in 1...4 { cache.insert(line(), for: id) }

    #expect(cachedIDs(cache, among: 1...4) == [1, 2, 3])
}

@Test func rowsNoLongerProtectedLeaveDownToTheBudget() {
    let cache = cache(holding: 1)
    cache.protect([1, 2, 3])
    for id: UInt64 in 1...3 { cache.insert(line(), for: id) }

    cache.protect([2])

    #expect(cachedIDs(cache, among: 1...3) == [2])
}

@Test func concurrentReadsAndWritesKeepTheBudget() {
    let kept = 8
    let cache = cache(holding: kept)
    let shared = line()
    let rowCount = 2_000

    DispatchQueue.concurrentPerform(iterations: rowCount) { index in
        cache.protect([UInt64(index)])
        cache.insert(shared, for: UInt64(index))
        _ = cache.line(for: UInt64(index / 2))
    }
    cache.protect([])

    #expect(cachedIDs(cache, among: 0...UInt64(rowCount - 1)).count == kept)
}
