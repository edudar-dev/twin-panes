import AppKit
import Testing

@testable import WorkspaceKit

@Suite struct WrappingRowLayoutTests {
    private typealias Item = WrappingRowLayout.Item

    private static let metrics = WrappingRowLayout.Metrics(
        horizontalInset: 10, verticalInset: 5, spacing: 8, lineSpacing: 4)

    private func item(_ width: CGFloat, height: CGFloat = 20) -> CGSize {
        CGSize(width: width, height: height)
    }

    private func arrange(_ items: [Item], width: CGFloat) -> WrappingRowLayout {
        .arrange(items, width: width, metrics: Self.metrics)
    }

    @Test func itemsThatFitShareOneLine() {
        let layout = arrange([Item(size: item(50)), Item(size: item(60))], width: 200)
        #expect(
            layout.frames == [
                CGRect(x: 10, y: 5, width: 50, height: 20),
                CGRect(x: 68, y: 5, width: 60, height: 20),
            ])
        #expect(layout.height == 30)
    }

    @Test func anItemThatDoesNotFitStartsTheNextLine() {
        let layout = arrange([Item(size: item(80)), Item(size: item(80))], width: 150)
        #expect(layout.frames[1] == CGRect(x: 10, y: 29, width: 80, height: 20))
        #expect(layout.height == 54)
    }

    @Test func anItemWiderThanTheRowIsCutToIt() {
        let layout = arrange([Item(size: item(500))], width: 100)
        #expect(layout.frames == [CGRect(x: 10, y: 5, width: 80, height: 20)])
    }

    @Test func aTrailingItemEndsAtTheTrailingInset() {
        let layout = arrange(
            [Item(size: item(50)), Item(size: item(30), isTrailing: true), Item(size: item(30))],
            width: 200)
        #expect(layout.frames[1].minX == 122)
        #expect(layout.frames[2].maxX == 190)
    }

    @Test func aTrailingItemAloneOnItsLineStillEndsAtTheTrailingInset() {
        let layout = arrange(
            [Item(size: item(90)), Item(size: item(40), isTrailing: true)], width: 140)
        #expect(layout.frames[1] == CGRect(x: 90, y: 29, width: 40, height: 20))
    }

    @Test func aFillingItemTakesTheRoomItsLineHasLeft() {
        let layout = arrange(
            [Item(size: item(40)), Item(size: item(100), fills: true), Item(size: item(30))],
            width: 300)
        #expect(layout.frames[1].width == 194)
        #expect(layout.frames[2].maxX == 290)
    }

    @Test func itemsOfOneLineAreCentredInIt() {
        let layout = arrange(
            [Item(size: item(40, height: 10)), Item(size: item(40, height: 20))], width: 200)
        #expect(layout.frames[0].minY == 10)
        #expect(layout.frames[1].minY == 5)
    }

    @Test func aRowStartsItsOwnLineAndAlignsWithTheItemAboveWhenItFits() {
        let items = [
            Item(size: item(40)), Item(size: item(100), fills: true), Item(size: item(80)),
            Item(size: item(10), fills: true, startsRow: true, alignsWith: 1),
            Item(size: item(30)),
        ]
        let wide = arrange(items, width: 300)
        #expect(wide.frames[3].minX == wide.frames[1].minX)
        #expect(wide.frames[3].width == wide.frames[1].width)
        #expect(wide.frames[4].minY == wide.frames[3].minY)
    }

    @Test func aRowThatCannotAlignFillsFromTheLeadingInset() {
        let items = [
            Item(size: item(60)), Item(size: item(150), fills: true),
            Item(size: item(100), fills: true, startsRow: true, alignsWith: 1),
            Item(size: item(80)),
        ]
        let narrow = arrange(items, width: 240)
        #expect(narrow.frames[1].minX == 78)
        #expect(narrow.frames[2] == CGRect(x: 10, y: 29, width: 132, height: 20))
        #expect(narrow.frames[3] == CGRect(x: 150, y: 29, width: 80, height: 20))
    }

    @Test(arguments: [40, 120, 240, 500] as [CGFloat])
    func nothingOverlapsOrLeavesTheRow(width: CGFloat) {
        let items = [
            Item(size: item(90)), Item(size: item(200), fills: true), Item(size: item(70)),
            Item(size: item(25), isTrailing: true), Item(size: item(60), startsRow: true),
        ]
        let layout = arrange(items, width: width)
        for (index, frame) in layout.frames.enumerated() {
            #expect(frame.minX >= 10 && frame.maxX <= width - 10)
            #expect(frame.maxY <= layout.height - 5)
            for other in layout.frames.dropFirst(index + 1) {
                #expect(!frame.intersects(other))
            }
        }
    }
}

@MainActor
@Suite struct WrappingRowViewTests {
    private static let rowWidth: CGFloat = 240
    private static let titleShare: CGFloat = 80

    @Test func longTextThatMayShrinkKeepsTheNextControlOnItsLine() {
        let title = NSTextField(labelWithString: String(repeating: "long name ", count: 10))
        title.lineBreakMode = .byTruncatingMiddle
        let button = NSButton(title: "Edit", target: nil, action: nil)
        let row = WrappingRowView(
            [.init(title, fills: true, shrinksTo: Self.titleShare), .init(button)],
            metrics: .init(horizontalInset: 10, verticalInset: 5, spacing: 8, lineSpacing: 4))
        row.frame = CGRect(x: 0, y: 0, width: Self.rowWidth, height: 40)
        row.layout()
        let shown = button.alignmentRect(forFrame: button.frame)
        #expect(shown.midY == title.alignmentRect(forFrame: title.frame).midY)
        #expect(shown.maxX == Self.rowWidth - 10)
    }
}
