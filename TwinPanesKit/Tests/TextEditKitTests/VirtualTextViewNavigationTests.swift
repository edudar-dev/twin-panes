import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let narrowSize = NSSize(width: 60, height: 100)
private let longRow = ["abcdefgh\n"]
private let shapingQueue = DispatchQueue(label: "virtual text view test navigation")
/// At most `InMemoryVirtualText.bytesPerRow` bytes each; the last of a row's characters
/// takes the bytes left over.
private let sampleRows = ["ab cd\n", "héllo\n", "😀x yz\n"]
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

    #expect(carets(from: 0, [.left, .left], in: view) == [0, 0])
    #expect(carets(from: 30, [.right, .right], in: view) == [30, 30])
}

@Test @MainActor func shiftExtendsFromTheAnchor() async {
    let (view, _) = await shown()
    view.select(3..<3)

    view.move(.right, extending: true)
    view.move(.right, extending: true)
    view.move(.left, extending: true)

    #expect(view.selection == VirtualTextSelection(anchor: 3, head: 4))
}

@Test(arguments: [(VirtualTextMotion.left, UInt64(2)), (.right, 14)])
@MainActor func anUnshiftedMotionGoesFromTheEdgeOfTheSelectionOnItsSide(
    motion: VirtualTextMotion, caret: UInt64
) async {
    let (view, _) = await shown(["abcdef\n", "ghijkl\n", "mnopqr\n"])
    view.select(2..<14)

    view.move(motion, extending: false)

    #expect(view.selection == .caret(at: caret))
}

@Test @MainActor func movingTheCaretOutOfViewScrollsJustFarEnough() async throws {
    let (view, content) = await shown(rowCount: manyRows)
    // Only partly in view.
    let lastRow = try #require(view.viewport).scroll.visibleRowCapacity - 1
    let byte = UInt64(lastRow - 1) * InMemoryVirtualText.bytesPerRow
    view.select(byte..<byte)

    // Through the row's characters, to the next one.
    for _ in 0..<(sampleRows[(lastRow - 1) % sampleRows.count].count) {
        view.move(.right, extending: false)
    }
    await settle(content, shaping: shapingQueue)

    let bottom = view.rowTop(lastRow) + view.rowHeight
    #expect(view.viewport?.scroll.topRow == 0)
    #expect(bottom == Double(view.textRect.height - view.inset.bottom))
}

@Test @MainActor func aCaretFarAlongARowIsScrolledToSideways() async {
    let (view, _) = await shown(longRow, size: narrowSize)

    for _ in longRow[0].dropLast() { view.move(.right, extending: false) }
    #expect(view.horizontalOffset > 0)
    for _ in longRow[0].dropLast() { view.move(.left, extending: false) }
    #expect(view.horizontalOffset == 0)
}

private let rightArrow = "\u{F703}"

private let standardKeys: [(String, NSEvent.ModifierFlags, VirtualTextSelection)] = [
    (rightArrow, [], .caret(at: 1)),
    (rightArrow, .shift, VirtualTextSelection(anchor: 0, head: 1)),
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
