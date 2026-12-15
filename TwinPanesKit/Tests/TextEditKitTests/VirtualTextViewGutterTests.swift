import AppKit
import Testing
import WorkspaceKit

@testable import TextEditKit

private let size = NSSize(width: 300, height: 100)
private let rows: UInt64 = 1000
private let farRow: UInt64 = 500
private let manyLines: UInt64 = 1_000_000
private let longRow = String(repeating: "long ", count: 200)
private let partOfARow = 5.0
/// How far brightness must be from the background's to count as a label.
private let visibleDifference: CGFloat = 0.2
private let shapingQueue = DispatchQueue(label: "virtual text gutter test shaping")

@MainActor
private func shown(
    _ content: InMemoryVirtualText, appearance: NSAppearance.Name = .aqua
) async -> VirtualTextView {
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.appearance = NSAppearance(named: appearance)
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return view
}

@MainActor
private func gutterWidth(for lineCount: UInt64) -> Double {
    Double(LineNumbering.thickness(forLineCount: Int(lineCount)))
}

@MainActor
private func labels(_ view: VirtualTextView) -> [String] { view.gutterLabels().map(\.text) }

/// The gutter's pixels beside the rows, without the separator at its edge.
@MainActor
private func gutterPixels(_ view: VirtualTextView) throws -> [NSColor] {
    let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: image)
    let scale = Double(image.pixelsWide) / view.bounds.width
    return try (0..<Int(view.textRect.height * scale)).flatMap { y in
        try (0..<Int((view.gutterWidth - 1) * scale)).map { x in
            try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        }
    }
}

@Test @MainActor func exactRowsShowTheirLineNumbersAndContinuationsAnArrow() async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.continuationRows = [1, 2]

    let view = await shown(content)

    #expect(labels(view).prefix(4) == ["1", "↪", "↪", "2"])
}

@Test @MainActor func rowsPastTheFrontierShowATildeUntilTheIndexReachesThem() async {
    let content = InMemoryVirtualText(rowCount: rows, indexed: 0)
    let view = await shown(content)
    view.viewport?.move { $0.jump(toByte: farRow * InMemoryVirtualText.bytesPerRow) }
    await settle(content, shaping: shapingQueue)
    #expect(Set(labels(view)) == ["~"])

    content.index(rows: rows)
    await settle(content, shaping: shapingQueue)

    #expect(labels(view).first == "\(farRow + 1)")
}

@Test @MainActor func labelsStandBesideTheirPartlyScrolledRows() async {
    let content = InMemoryVirtualText(rowCount: rows)
    let view = await shown(content)

    view.viewport?.move { $0.scroll(by: view.rowHeight + partOfARow) }
    await settle(content, shaping: shapingQueue)

    let first = view.inset.top - partOfARow
    #expect(view.gutterLabels().first == VirtualTextGutterLabel(text: "2", minY: first))
    #expect(view.gutterLabels().dropFirst().first?.minY == first + view.rowHeight)
}

@Test(arguments: [NSScroller.Style.legacy, .overlay])
@MainActor func theTextAndItsScrollerStartAfterTheGutter(style: NSScroller.Style) async {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let scrollers = VirtualScrollers(styleProvider: { style }, animateTransitions: false)
    let view = VirtualTextView(shapingQueue: shapingQueue, scrollers: scrollers)
    view.content = content
    view.setFrameSize(NSSize(width: 400, height: 200))
    await settle(content, shaping: shapingQueue)

    #expect(view.gutterWidth == gutterWidth(for: rows))
    #expect(Double(view.textRect.minX) == view.gutterWidth)
    #expect(view.horizontalScroller.frame.minX == view.textRect.minX)
    if style == .legacy {
        #expect(view.textRect.maxX == view.scroller.frame.minX)
        #expect(view.horizontalScroller.frame.width == view.textRect.width)
    } else {
        #expect(view.textRect.maxX == view.bounds.width)
        #expect(view.scroller.frame.maxX == view.bounds.width)
        #expect(view.horizontalScroller.frame.maxX == view.scroller.frame.minX)
    }
}

@Test @MainActor func theGutterWidensAsLongerLineNumbersAreFound() async {
    let content = InMemoryVirtualText(rowCount: manyLines, indexed: rows)
    let view = await shown(content)
    let before = view.textRect.minX

    content.index(rows: manyLines)
    await settle(content, shaping: shapingQueue)

    #expect(view.textRect.minX > before)
    #expect(view.gutterWidth == gutterWidth(for: manyLines))
}

@Test @MainActor func withoutContentThereIsNoGutter() async {
    let view = await shown(InMemoryVirtualText(rowCount: rows))

    view.content = nil

    #expect(view.textRect.minX == 0)
}

@Test @MainActor func theGutterStaysPutWhileTheTextScrollsSideways() async throws {
    let content = InMemoryVirtualText(rowCount: rows)
    content.text = { _ in longRow }
    let view = await shown(content)
    let before = try gutterPixels(view)

    view.horizontalScroller.doubleValue = 1
    _ = view.horizontalScroller.target?.perform(
        view.horizontalScroller.action, with: view.horizontalScroller)

    #expect(view.horizontalOffset > 0)
    #expect(Set(before).count > 1)
    #expect(try gutterPixels(view) == before)
}

@Test @MainActor func theGutterFollowsTheAppearance() async throws {
    let view = await shown(InMemoryVirtualText(rowCount: rows))
    let light = try gutterPixels(view).map(\.brightnessComponent)

    view.appearance = NSAppearance(named: .darkAqua)
    let dark = try gutterPixels(view).map(\.brightnessComponent)

    let lightBackground = try #require(light.first)
    let darkBackground = try #require(dark.first)
    #expect(darkBackground < lightBackground)
    #expect(light.contains { $0 < lightBackground - visibleDifference })
    #expect(dark.contains { $0 > darkBackground + visibleDifference })
}
