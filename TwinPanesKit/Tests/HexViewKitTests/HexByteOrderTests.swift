import AppKit
import Testing

@testable import HexViewKit

@Suite struct HexByteOrderTests {
    static let rowBytes = 16
    static let groupings = HexViewOptions.allowedGrouping

    static func layout(_ grouping: Int, _ order: HexViewOptions.ByteOrder) -> HexLayout {
        HexLayout(options: HexViewOptions(grouping: grouping, byteOrder: order), length: 64)
    }

    @Test(arguments: groupings)
    func bigEndianKeepsFileOrder(grouping: Int) {
        let plain = HexLayout(options: HexViewOptions(grouping: grouping), length: 64)
        let layout = Self.layout(grouping, .bigEndian)
        #expect(!layout.options.reversesGroups)
        #expect((0..<Self.rowBytes).map(layout.hexCell) == (0..<Self.rowBytes).map(plain.hexCell))
    }

    /// Byte `k` of a group of `g` is drawn where byte `g-1-k` is in file order.
    @Test(arguments: groupings)
    func littleEndianMirrorsEachGroup(grouping: Int) {
        let file = Self.layout(grouping, .bigEndian)
        let layout = Self.layout(grouping, .littleEndian)
        #expect(layout.options.reversesGroups == (grouping > 1))
        for index in 0..<Self.rowBytes {
            let start = index / grouping * grouping
            #expect(layout.hexCell(index) == file.hexCell(start + grouping - 1 - (index - start)))
        }
        #expect(layout.textStart == file.textStart)
        #expect((0..<Self.rowBytes).map(layout.textCell) == (0..<Self.rowBytes).map(file.textCell))
    }

    @Test(arguments: groupings)
    func everyByteCellHitsThatByte(grouping: Int) {
        let layout = Self.layout(grouping, .littleEndian)
        for index in 0..<Self.rowBytes {
            for half in [0.25, 1.5] {
                let hit = layout.hit(cell: Double(layout.hexCell(index)) + half)
                #expect(hit?.index == index && hit?.column == .hex)
            }
        }
    }

    /// Every range covers exactly the cells of its bytes, in runs that don't touch.
    @Test(arguments: groupings)
    func spansCoverExactlyTheSelectedBytes(grouping: Int) {
        for order in HexViewOptions.ByteOrder.allCases {
            let layout = Self.layout(grouping, order)
            for first in 0..<Self.rowBytes {
                for end in (first + 1)...Self.rowBytes {
                    let spans = layout.hexSpans(first..<end)
                    for index in 0..<Self.rowBytes {
                        let cell = layout.hexCell(index)
                        let inside = spans.contains { $0.contains(cell) && $0.contains(cell + 1) }
                        #expect(inside == (first..<end).contains(index))
                    }
                    let apart = zip(spans, spans.dropFirst()).allSatisfy {
                        $0.upperBound < $1.lowerBound
                    }
                    #expect(apart)
                }
            }
        }
    }

    @Test func aPartialSelectionInAReversedGroupSplitsIntoTwoRuns() {
        let layout = Self.layout(4, .littleEndian)
        // Bytes 2…5: the left half of the first group and the right half of the second.
        #expect(layout.hexSpans(2..<6).count == 2)
        #expect(layout.hexSpans(0..<8).count == 1)
        #expect(layout.hexSpans(3..<3).isEmpty)
    }
}

@MainActor
@Suite struct HexByteOrderViewTests {
    static let grouping = 4
    let source = FakeHexSource(count: 10)
    let view = HexView(frame: NSRect(x: 0, y: 0, width: 700, height: 200))

    init() {
        source.cached = true
        view.options = HexViewOptions(grouping: Self.grouping, byteOrder: .littleEndian)
        view.dataSource = source
    }

    /// The point in the middle of byte `index`'s digits in the first row.
    func hexPoint(_ index: Int) -> NSPoint {
        NSPoint(
            x: view.inset.left + Double(view.layout.hexCell(index) + 1) * view.charWidth,
            y: view.inset.top + view.rowHeight / 2)
    }

    @Test func clickingAShownByteSelectsItsFileOffset() {
        for index in 0..<10 { #expect(view.offset(at: hexPoint(index))?.0 == UInt64(index)) }
    }

    /// The short group at the end (bytes 8 and 9) keeps the mirrored places, so its two
    /// left places are blank; a click there lands on the last byte.
    @Test func aShortLastGroupLeavesItsHighPlacesBlank() {
        #expect(view.layout.hexCell(9) > view.layout.hexCell(7))
        #expect(view.layout.hexCell(9) < view.layout.hexCell(8))
        #expect(view.offset(at: hexPoint(11))?.0 == 9)
    }

    @Test func copyKeepsFileOrder() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        view.pasteboard = pasteboard
        view.select(0..<4)
        view.copySelection(as: .hex)
        let expected = HexCopy.string(source.data.prefix(Self.grouping), as: .hex)
        #expect(pasteboard.string(forType: .string) == expected)
    }
}
