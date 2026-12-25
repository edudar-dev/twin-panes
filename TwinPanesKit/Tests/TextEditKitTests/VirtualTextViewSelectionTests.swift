import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let shapingQueue = DispatchQueue(label: "virtual text view test selection")
/// At most `InMemoryVirtualText.bytesPerRow` bytes each, with the line break a row ends in.
private let sampleRows = ["ab cd\n", "héllo\n", "😀x yz\n"]
private let gutterClick = 1.0
private let hugeRowCount: UInt64 = 2_000_000
private let leftHalfOfGlyph = 0.25
private let rightHalfOfGlyph = 0.75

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

extension [VirtualTextRow?] {
    /// The row at `index`, nil when it is not in view or not loaded yet. A subscript past
    /// the end would end the whole test run without naming the test.
    func row(_ index: Int) -> VirtualTextRow? {
        indices.contains(index) ? self[index] : nil
    }
}

/// The place in row `index` of the view where the caret before `unit` is drawn.
@MainActor
private func point(_ view: VirtualTextView, row index: Int, unit: Int) throws -> CGPoint {
    let row = try #require(view.viewport?.visibleRows.row(index))
    let line = try #require(view.viewport?.lines.line(for: row.id))
    return CGPoint(
        x: view.textRect.minX + view.inset.left + line.caretX(forUnit: unit)
            - view.horizontalOffset,
        y: view.rowTop(index) + view.rowHeight / 2)
}

@Test @MainActor func aClickPutsTheCaretAtTheBytesOfTheCharacterBoundaryNearest() async throws {
    let (view, _) = await shown()

    view.pointerDown(at: try point(view, row: 1, unit: 2), clickCount: 1, extendsSelection: false)

    // "h" and "é" come before: 1 and 2 bytes into a row that starts at byte 10.
    #expect(view.selection == .caret(at: 13))
}

@Test @MainActor func aClickPastTheEndOfARowStopsBeforeItsLineBreak() async throws {
    let (view, _) = await shown()
    var end = try point(view, row: 0, unit: 5)
    end.x += 100

    view.pointerDown(at: end, clickCount: 1, extendsSelection: false)

    #expect(view.selection == .caret(at: 5))
}

@Test @MainActor func aClickBelowTheLastRowGoesToItsRowAtThatColumn() async throws {
    let (view, _) = await shown()
    var below = try point(view, row: 2, unit: 0)
    below.y += 100

    view.pointerDown(at: below, clickCount: 1, extendsSelection: false)

    #expect(view.selection == .caret(at: 20))
}

@Test @MainActor func draggingSelectsFromTheClickToThePointer() async throws {
    let (view, _) = await shown()
    view.pointerDown(at: try point(view, row: 0, unit: 1), clickCount: 1, extendsSelection: false)

    view.pointerDragged(to: try point(view, row: 1, unit: 3))

    #expect(view.selection == VirtualTextSelection(anchor: 1, head: 14))
    view.pointerDragged(to: try point(view, row: 0, unit: 0))
    #expect(view.selection == VirtualTextSelection(anchor: 1, head: 0))
    view.pointerUp()
}

@Test @MainActor func aDragDoesNotAskTheContentForRows() async throws {
    let (view, content) = await shown()
    view.pointerDown(at: try point(view, row: 0, unit: 1), clickCount: 1, extendsSelection: false)
    let requests = content.requests.count

    view.pointerDragged(to: try point(view, row: 2, unit: 2))

    #expect(content.requests.count == requests)
    view.pointerUp()
}

@Test @MainActor func shiftClickKeepsTheAnchor() async throws {
    let (view, _) = await shown()
    view.pointerDown(at: try point(view, row: 0, unit: 3), clickCount: 1, extendsSelection: false)

    view.pointerDown(at: try point(view, row: 1, unit: 1), clickCount: 1, extendsSelection: true)

    #expect(view.selection == VirtualTextSelection(anchor: 3, head: 11))
    view.pointerDown(at: try point(view, row: 0, unit: 1), clickCount: 1, extendsSelection: true)
    #expect(view.selection == VirtualTextSelection(anchor: 3, head: 1))
}

@Test @MainActor func aDoubleClickSelectsTheWordWhicheverHalfItHit() async throws {
    let (view, _) = await shown()
    // The right half of "d": the nearest caret place is after it.
    var onD = try point(view, row: 0, unit: 4)
    onD.x += 1

    view.pointerDown(at: onD, clickCount: 2, extendsSelection: false)

    #expect(view.selection.range == 3..<5)
}

@Test @MainActor func aDoubleClickOnTheRightHalfOfAWordsLastCharacterSelectsIt() async throws {
    let (view, _) = await shown()
    let afterA = try point(view, row: 0, unit: 1)
    let afterB = try point(view, row: 0, unit: 2)
    var onRightHalfOfB = afterA
    onRightHalfOfB.x += (afterB.x - afterA.x) * rightHalfOfGlyph

    view.pointerDown(at: onRightHalfOfB, clickCount: 2, extendsSelection: false)

    #expect(view.selection.range == 0..<2)
}

@Test @MainActor func aDoubleClickOnEitherHalfOfASurrogatePairSelectsTheSameWord() async throws {
    let (view, _) = await shown()
    let before = try point(view, row: 2, unit: 0)
    let after = try point(view, row: 2, unit: 2)
    var onLeftHalf = before
    onLeftHalf.x += (after.x - before.x) * leftHalfOfGlyph
    var onRightHalf = before
    onRightHalf.x += (after.x - before.x) * rightHalfOfGlyph

    view.pointerDown(at: onLeftHalf, clickCount: 2, extendsSelection: false)
    let leftHalfSelection = view.selection
    view.pointerDown(at: onRightHalf, clickCount: 2, extendsSelection: false)

    #expect(view.selection == leftHalfSelection)
}

/// Double-clicks each half of the character at `unit` of "ab שלום cd" and returns what
/// each selected.
@MainActor
private func doubleClickSelections(
    inEachHalfOfUnit unit: Int
) async throws -> [Range<UInt64>] {
    let (view, _) = await shown(["ab שלום cd\n"])
    let row = try #require(view.viewport?.visibleRows.row(0))
    let line = try #require(view.viewport?.lines.line(for: row.id))
    let extent = try #require(
        ShapedTextLine.extents(of: [unit..<unit + 1], in: line.line, text: row.text).first)
    var selections: [Range<UInt64>] = []
    for half in [leftHalfOfGlyph, rightHalfOfGlyph] {
        var click = try point(view, row: 0, unit: 0)
        click.x += extent.lowerBound + (extent.upperBound - extent.lowerBound) * half
        view.pointerDown(at: click, clickCount: 2, extendsSelection: false)
        selections.append(view.selection.range)
    }
    return selections
}

private let hebrewWordBytes: Range<UInt64> = 3..<11
private let hebrewFirstLetterUnit = 3
private let hebrewLastLetterUnit = 6

@Test @MainActor func doubleClickingAHebrewWordsFirstLetterSelectsTheWord() async throws {
    let selections = try await doubleClickSelections(inEachHalfOfUnit: hebrewFirstLetterUnit)

    #expect(selections == [hebrewWordBytes, hebrewWordBytes])
}

@Test @MainActor func doubleClickingAHebrewWordsLastLetterSelectsTheWord() async throws {
    let selections = try await doubleClickSelections(inEachHalfOfUnit: hebrewLastLetterUnit)

    #expect(selections == [hebrewWordBytes, hebrewWordBytes])
}

@Test @MainActor func aDoubleClickWordIsMeasuredInBytesNotUnits() async throws {
    let (view, _) = await shown()

    view.pointerDown(at: try point(view, row: 1, unit: 1), clickCount: 2, extendsSelection: false)

    #expect(view.selection.range == 10..<16)
}

@Test @MainActor func aTripleClickSelectsTheRowWithItsLineBreak() async throws {
    let (view, _) = await shown()

    view.pointerDown(at: try point(view, row: 1, unit: 2), clickCount: 3, extendsSelection: false)

    #expect(view.selection.range == 10..<20)
}

@Test @MainActor func aClickInTheGutterSelectsItsRowAndADragGoesByRows() async throws {
    let (view, _) = await shown()
    #expect(view.gutterWidth > gutterClick)
    let rowY = view.rowTop(1) + view.rowHeight / 2

    view.pointerDown(at: CGPoint(x: gutterClick, y: rowY), clickCount: 1, extendsSelection: false)
    #expect(view.selection.range == 10..<20)
    view.pointerDragged(to: CGPoint(x: gutterClick, y: view.rowTop(2) + view.rowHeight / 2))

    #expect(view.selection.range == 10..<30)
    view.pointerUp()
}

@Test @MainActor func holdingThePointerBelowTheTextScrollsAndSelectsFurther() async throws {
    let (view, content) = await shown(rowCount: 100)
    view.pointerDown(at: try point(view, row: 0, unit: 0), clickCount: 1, extendsSelection: false)
    view.pointerDragged(to: CGPoint(x: 100, y: view.textRect.height + 40))
    let head = view.selection.head

    view.autoscrollStep()
    await settle(content, shaping: shapingQueue)
    view.autoscrollStep()

    #expect((view.viewport?.scroll.topRow ?? 0) > 0)
    #expect(view.selection.head > head)
    view.pointerUp()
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

private let tailRowText = "ab cd\n"
private let tailRowBytes: Range<UInt64> = 0..<UInt64(tailRowText.utf8.count)
private let afterRowByte = tailRowBytes.upperBound + 3

/// The extents of a selection in one row of `tailRowText`, and the row's own width.
@MainActor
private func extents(
    selecting range: Range<UInt64>
) async -> (
    extents: [Range<CGFloat>], width: CGFloat
) {
    let (view, _) = await shown([tailRowText])
    let font = NSFont.monospacedSystemFont(
        ofSize: TextModeViewController.fontSize, weight: .regular)
    // One byte per character, as the text is ASCII.
    let offsets = Array(tailRowBytes)
    let row = VirtualTextRow(
        id: 0, text: tailRowText, spans: [], label: .pending,
        byteOffsets: offsets + [tailRowBytes.upperBound])
    let line = ShapedTextLine(row, font: font)
    view.select(range)
    return (view.selectionExtents(of: row, in: line), line.width)
}

@Test @MainActor func aPartlySelectedRowThatTheSelectionLeavesShowsALineBreakTail() async {
    let (shownExtents, width) = await extents(selecting: 3..<afterRowByte)

    #expect(shownExtents.last?.upperBound ?? 0 > width)
}

@Test @MainActor func aWholeRowSelectedUpToItsLineBreakShowsALineBreakTail() async {
    let (shownExtents, width) = await extents(selecting: tailRowBytes)

    #expect(shownExtents.last?.upperBound ?? 0 > width)
}

@Test @MainActor func aPartlySelectedRowThatTheSelectionEndsInShowsNoTail() async {
    let (shownExtents, width) = await extents(selecting: 1..<3)

    #expect(shownExtents.last?.upperBound ?? 0 <= width)
}
