import AppKit
import CoreText
import Testing

@testable import TextEditKit

private let fontSize: CGFloat = 13

private func shaper(
    _ cache: ShapedLineCache, queue: DispatchQueue = DispatchQueue(label: "shaper test")
) -> VirtualTextLineShaper {
    VirtualTextLineShaper(
        font: .monospacedSystemFont(ofSize: fontSize, weight: .regular), cache: cache,
        queue: queue)
}

private func row(_ id: UInt64, _ text: String = "abc") -> VirtualTextRow {
    VirtualTextRow(id: id, text: text, spans: [], label: .pending)
}

private func shape(_ rows: [VirtualTextRow], with shaper: VirtualTextLineShaper) async {
    await withCheckedContinuation { continuation in
        shaper.shape(rows) { continuation.resume() }
    }
}

private func unitCount(_ line: ShapedTextLine?) -> Int? {
    line.map { CTLineGetStringRange($0.line).length }
}

@Test func theShaperCachesEachRowUnderItsID() async {
    let cache = ShapedLineCache()

    await shape([row(1, "a"), row(2, "ab")], with: shaper(cache))

    #expect(unitCount(cache.line(for: 1)) == 1)
    #expect(unitCount(cache.line(for: 2)) == 2)
}

@Test func theShaperLeavesACachedRowAsItIs() async throws {
    let cache = ShapedLineCache()
    let shaper = shaper(cache)
    await shape([row(1)], with: shaper)
    let first = try #require(cache.line(for: 1))

    await shape([row(1)], with: shaper)

    #expect(cache.line(for: 1)?.line === first.line)
}

@Test func theShaperMarksACachedRowsNewHighlightsWithoutShapingIt() async throws {
    let cache = ShapedLineCache()
    let shaper = shaper(cache)
    await shape([row(1)], with: shaper)
    let first = try #require(cache.line(for: 1))
    var marked = row(1)
    marked.highlights = [0..<1]

    await shape([marked], with: shaper)

    #expect(cache.line(for: 1)?.line === first.line)
    #expect(cache.line(for: 1)?.highlightExtents.count == 1)
}

@Test func aLaterRequestSupersedesTheRowsStillQueued() {
    let cache = ShapedLineCache()
    let queue = DispatchQueue(label: "held shaper test")
    let shaper = shaper(cache, queue: queue)
    let supersededCompleted = DispatchSemaphore(value: 0)
    queue.suspend()
    shaper.shape([row(1)]) { supersededCompleted.signal() }
    shaper.shape([row(2)]) {}

    queue.resume()
    queue.sync {}

    #expect(cache.line(for: 1) == nil)
    #expect(cache.line(for: 2) != nil)
    #expect(supersededCompleted.wait(timeout: .now()) == .success)
}
