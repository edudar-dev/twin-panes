import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let shapingQueue = DispatchQueue(label: "virtual text view test selection")
/// At most `InMemoryVirtualText.bytesPerRow` bytes each, with the line break a row ends in.
private let sampleRows = ["ab cd\n", "héllo\n", "😀x yz\n"]
private let hugeRowCount: UInt64 = 2_000_000

@MainActor
private func shown(
    _ rows: [String] = sampleRows, rowCount: UInt64? = nil
) async -> (
    VirtualTextView, InMemoryVirtualText
) {
    let content = InMemoryVirtualText(rowCount: rowCount ?? UInt64(rows.count))
    content.text = { rows[Int($0) % rows.count] }
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return (view, content)
}

@Test @MainActor func selectAllCoversTheTextWithoutReadingAnyOfIt() async {
    let (view, content) = await shown(rowCount: hugeRowCount)
    let requests = content.requests

    view.selectAll(nil)

    #expect(view.selectedBytes == view.textBounds)
    #expect(view.textBounds == 0..<hugeRowCount * InMemoryVirtualText.bytesPerRow)
    #expect(content.requests == requests)
}

@Test @MainActor func aSelectionCarriedInIsCutToTheText() async {
    let (view, _) = await shown()

    view.select(5..<999)

    #expect(view.selectedBytes == 5..<30)
}

@Test @MainActor func selectionChangesAreReportedOnce() async throws {
    let (view, _) = await shown()
    var reported: [VirtualTextSelection] = []
    view.onSelectionChange = { reported.append($0) }

    view.select(2..<4)
    view.select(2..<4)

    #expect(reported == [VirtualTextSelection(anchor: 2, head: 4)])
}

@Test @MainActor func anotherContentStartsWithACaretAtItsStart() async {
    let (view, _) = await shown()
    view.select(2..<4)

    view.content = InMemoryVirtualText(rowCount: 3)

    #expect(view.selection == .caret(at: 0))
}

/// The color of a pixel just inside the top of a row's band, where no glyph reaches.
@MainActor
private func backdrop(of view: VirtualTextView, row: Int) throws -> NSColor {
    let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: image)
    let scale = Double(image.pixelsWide) / view.bounds.width
    let x = Int((view.textRect.minX + view.inset.left + 2) * scale)
    let y = Int((view.rowTop(row) + 1) * scale)
    return try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
}

@Test @MainActor func aSelectedRowIsPaintedAndAnotherIsNot() async throws {
    let (view, _) = await shown()
    view.appearance = NSAppearance(named: .aqua)
    let plain = try backdrop(of: view, row: 1)

    view.select(0..<10)

    let selected = try backdrop(of: view, row: 0)
    #expect(abs(selected.brightnessComponent - plain.brightnessComponent) > 0.05)
    #expect(try backdrop(of: view, row: 1) == plain)
}
