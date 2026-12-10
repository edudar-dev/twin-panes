import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let narrowSize = NSSize(width: 60, height: 100)
private let shapingQueue = DispatchQueue(label: "virtual text view test navigation")
/// At most `InMemoryVirtualText.bytesPerRow` bytes each; the last of a row's characters
/// takes the bytes left over.
private let sampleRows = ["ab cd\n", "héllo\n", "😀x yz\n"]
/// Pieces of a hard-split line: ten bytes each and no line break.
private let splitRows = ["abcdefghij", "klmnopqrst", "uvwxyzabcd"]
private let manyRows: UInt64 = 200

@MainActor
private func shown(
    _ rows: [String] = sampleRows, rowCount: UInt64? = nil, size: NSSize = size
) async -> (VirtualTextView, InMemoryVirtualText) {
    let content = InMemoryVirtualText(rowCount: rowCount ?? UInt64(rows.count))
    content.text = { rows[Int($0) % rows.count] }
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return (view, content)
}

/// The caret after each of `motions` in turn, starting at `byte`.
@MainActor
private func carets(
    from byte: UInt64, _ motions: [VirtualTextMotion], in view: VirtualTextView
) -> [UInt64] {
    view.select(byte..<byte)
    return motions.map {
        view.move($0, extending: false)
        return view.selection.head
    }
}

@Test @MainActor func leftAndRightStepOverWholeCharacters() async {
    // A combining mark, a surrogate pair and a CR LF.
    let (view, _) = await shown(["e\u{301}😀x\r\n", "ab\n"])

    #expect(carets(from: 0, [.right, .right, .right, .right], in: view) == [3, 7, 8, 10])
    #expect(carets(from: 10, [.left, .left, .left, .left], in: view) == [8, 7, 3, 0])
}

@Test @MainActor func aCaretInsideACharacterMovesToItsEdges() async {
    let (view, _) = await shown()

    #expect(carets(from: 22, [.left], in: view) == [20])
    #expect(carets(from: 22, [.right], in: view) == [24])
}

/// Logical movement, unlike `NSTextView`'s visual left and right.
@Test @MainActor func rightInRightToLeftTextGoesOnThroughTheString() async {
    let (view, _) = await shown(["ab שלו\n"])

    #expect(carets(from: 3, [.right, .right, .left], in: view) == [5, 7, 5])
}

@Test @MainActor func theEndsOfTheTextStopTheCaret() async {
    let (view, _) = await shown()

    #expect(carets(from: 0, [.left, .wordLeft, .up], in: view) == [0, 0, 0])
    #expect(carets(from: 30, [.right, .wordRight, .down], in: view) == [30, 30, 30])
}

@Test @MainActor func shiftExtendsFromTheAnchor() async {
    let (view, _) = await shown()
    view.select(3..<3)

    view.move(.right, extending: true)
    view.move(.right, extending: true)
    view.move(.left, extending: true)

    #expect(view.selection == VirtualTextSelection(anchor: 3, head: 4))
}

@Test(arguments: [
    (VirtualTextMotion.left, UInt64(2)), (.right, 14), (.up, 0), (.down, 24),
    (.rowStart, 0), (.rowEnd, 16),
])
@MainActor func anUnshiftedMotionGoesFromTheEdgeOfTheSelectionOnItsSide(
    motion: VirtualTextMotion, caret: UInt64
) async {
    let (view, _) = await shown(["abcdef\n", "ghijkl\n", "mnopqr\n"])
    view.select(2..<14)

    view.move(motion, extending: false)

    #expect(view.selection == .caret(at: caret))
}

@Test @MainActor func optionMovesByWordsAcrossRows() async {
    let (view, _) = await shown()

    #expect(carets(from: 0, [.wordRight, .wordRight, .wordRight], in: view) == [2, 5, 16])
    #expect(carets(from: 10, [.wordLeft, .wordLeft], in: view) == [3, 0])
}

@Test @MainActor func theRowEndIsBeforeItsLineBreak() async {
    let (view, _) = await shown()

    #expect(carets(from: 11, [.rowEnd, .rowEnd, .rowStart], in: view) == [16, 16, 10])
}

@Test @MainActor func theEndOfAHardSplitRowStaysOnThatRow() async {
    let (view, _) = await shown(splitRows)

    #expect(carets(from: 2, [.rowEnd, .rowEnd, .rowStart], in: view) == [10, 10, 0])
    #expect(carets(from: 2, [.rowEnd, .right], in: view) == [10, 11])
    #expect(carets(from: 2, [.rowEnd, .left], in: view) == [10, 9])
}

@Test @MainActor func downFromTheEndOfAHardSplitRowSkipsNoRow() async {
    let (view, _) = await shown(splitRows)

    #expect(carets(from: 2, [.rowEnd, .down, .down, .up], in: view) == [10, 20, 30, 20])
}

@Test @MainActor func upAndDownKeepTheColumnAcrossAShorterRow() async {
    let (view, _) = await shown(["abcdefg\n", "h\n", "ijklmno\n"])

    #expect(carets(from: 5, [.down, .down, .up, .up], in: view) == [11, 25, 11, 5])
}

@Test @MainActor func anotherSelectionForgetsTheColumn() async {
    let (view, _) = await shown(["abcdefg\n", "h\n", "ijklmno\n"])
    view.select(5..<5)
    view.move(.down, extending: false)

    #expect(carets(from: 10, [.down], in: view) == [20])
}

@Test @MainActor func pageDownMovesTheCaretAndTheViewByAScreenLessARow() async throws {
    let (view, content) = await shown(rowCount: manyRows)
    let pageRows = try #require(view.viewport).scroll.visibleRowCapacity - 1

    view.move(.pageDown, extending: false)
    await settle(content, shaping: shapingQueue)

    #expect(view.selection == .caret(at: UInt64(pageRows) * InMemoryVirtualText.bytesPerRow))
    #expect(view.viewport?.scroll.topRow == UInt64(pageRows))
}

@Test @MainActor func movingTheCaretOutOfViewScrollsJustFarEnough() async throws {
    let (view, content) = await shown(rowCount: manyRows)
    // Only partly in view.
    let lastRow = try #require(view.viewport).scroll.visibleRowCapacity - 1
    let byte = UInt64(lastRow - 1) * InMemoryVirtualText.bytesPerRow
    view.select(byte..<byte)

    view.move(.down, extending: false)
    await settle(content, shaping: shapingQueue)

    let bottom = view.rowTop(lastRow) + view.rowHeight
    #expect(view.viewport?.scroll.topRow == 0)
    #expect(bottom == Double(view.textRect.height - view.inset.bottom))
}

@Test @MainActor func theEndOfTheTextIsShownWithoutTheRowsBefore() async {
    let (view, content) = await shown(rowCount: manyRows)

    view.move(.textEnd, extending: false)
    await settle(content, shaping: shapingQueue)

    #expect(view.selection == .caret(at: manyRows * InMemoryVirtualText.bytesPerRow))
    #expect(view.viewport?.visibleRows.last??.text == sampleRows[Int((manyRows - 1) % 3)])
}

private let farRow: UInt64 = 100  // past the rows loaded around the first

@MainActor
private func scrollFar(_ view: VirtualTextView, _ content: InMemoryVirtualText) async {
    view.viewport?.move { $0.scroll(by: Double(farRow) * view.rowHeight) }
    await settle(content, shaping: shapingQueue)
}

@Test(arguments: [false, true])
@MainActor func pageDownFarFromTheCaretTakesItAlong(extending: Bool) async throws {
    let (view, content) = await shown(rowCount: manyRows)
    let pageRows = try #require(view.viewport).scroll.visibleRowCapacity - 1
    await scrollFar(view, content)

    view.move(.pageDown, extending: extending)
    await settle(content, shaping: shapingQueue)

    let topRow = farRow + UInt64(pageRows)
    let caret = topRow * InMemoryVirtualText.bytesPerRow
    #expect(view.viewport?.scroll.topRow == topRow)
    #expect(view.selection == VirtualTextSelection(anchor: extending ? 0 : caret, head: caret))
}

@Test @MainActor func downFarFromTheCaretBringsItsRowBackAndThenMoves() async {
    let (view, content) = await shown(rowCount: manyRows)
    await scrollFar(view, content)

    view.move(.down, extending: false)
    await settle(content, shaping: shapingQueue)
    #expect(view.viewport?.scroll.topRow == 0)
    view.move(.down, extending: false)

    #expect(view.selection == .caret(at: InMemoryVirtualText.bytesPerRow))
}

@Test @MainActor func theEndOfAHardSplitRowIsScrolledToSideways() async {
    let (view, _) = await shown(splitRows, size: narrowSize)

    view.move(.rowEnd, extending: false)
    #expect(view.horizontalOffset > 0)
    view.move(.rowStart, extending: false)
    #expect(view.horizontalOffset == 0)
}

/// All but the last of many rows are wider than the narrow view.
@MainActor
private func shownWideWithShortLastRow() async -> (VirtualTextView, InMemoryVirtualText) {
    let wideRows = Array(repeating: splitRows[0], count: Int(manyRows) - 1)
    return await shown(wideRows + ["z\n"], size: narrowSize)
}

@Test @MainActor func aShortLastLineIsScrolledToSidewaysOnceLoaded() async {
    let (view, content) = await shownWideWithShortLastRow()
    view.move(.rowEnd, extending: false)
    #expect(view.horizontalOffset > 0)

    view.move(.textEnd, extending: false)
    await settle(content, shaping: shapingQueue)

    #expect(view.horizontalOffset == 0)
}

@Test @MainActor func scrollingSidewaysDropsARevealStillWaitingForItsRow() async {
    let (view, content) = await shownWideWithShortLastRow()
    view.move(.rowEnd, extending: false)

    view.move(.textEnd, extending: false)
    let chosenOffset = view.horizontalOffset / 2
    view.scrollHorizontally(to: chosenOffset)
    await settle(content, shaping: shapingQueue)

    #expect(view.horizontalOffset == chosenOffset)
}

private let rightArrow = "\u{F703}"
private let end = "\u{F72B}"

private let standardKeys: [(String, NSEvent.ModifierFlags, VirtualTextSelection)] = [
    (rightArrow, [], .caret(at: 1)),
    (rightArrow, .shift, VirtualTextSelection(anchor: 0, head: 1)),
    (rightArrow, .option, .caret(at: 2)),
    (rightArrow, .command, .caret(at: 5)),
    (rightArrow, [.command, .shift], VirtualTextSelection(anchor: 0, head: 5)),
    (end, [], .caret(at: 30)),
]

@Test(arguments: standardKeys)
@MainActor func theStandardKeysMoveTheCaret(
    key: String, modifiers: NSEvent.ModifierFlags, selection: VirtualTextSelection
) async throws {
    let (view, _) = await shown()
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers.union(.function),
            timestamp: 0, windowNumber: 0, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))

    view.keyDown(with: event)

    #expect(view.selection == selection)
}
