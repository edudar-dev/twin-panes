import AppKit
import Foundation
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

private struct MemoryBytes: ByteReading {
    let data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

private final class SwitchCount: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}

/// Text > Wrap Lines in the text view (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextWrapLinesTests {
    private static let windowSize = NSSize(width: 400, height: 300)
    private static let longLineLength = 5_000

    let controller = TextModeViewController()
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: windowSize),
        styleMask: [.titled], backing: .buffered, defer: false)

    init() { window.isReleasedWhenClosed = false }

    private var scrollView: NSScrollView? { controller.view as? NSScrollView }
    private var textView: NSTextView { controller.textView }

    private func show(_ text: String) async {
        window.contentViewController = controller
        window.setContentSize(Self.windowSize)
        await controller.load(MemoryBytes(data: Data(text.utf8)))
        window.layoutIfNeeded()
        window.displayIfNeeded()
    }

    private var longLine: String { String(repeating: "w", count: Self.longLineLength) }

    private func expectFrameCoversUsedBounds() throws {
        let layout = try #require(textView.textLayoutManager)
        let origin = textView.textContainerOrigin
        let used = layout.usageBoundsForTextContainer.offsetBy(dx: origin.x, dy: origin.y)
        #expect(used.width > Self.windowSize.width)
        #expect(textView.frame.width >= used.maxX)
    }

    @Test func linesWrapByDefault() async {
        await show("a\n" + longLine)
        #expect(controller.wrapsLines)
        #expect(textView.textContainer?.widthTracksTextView == true)
        #expect(scrollView?.hasHorizontalScroller == false)
    }

    @Test func togglingSwitchesTheContainerTrackingAndTheScroller() async {
        await show("a\n" + longLine)
        controller.setWrapsLines(false)
        #expect(!controller.wrapsLines)
        #expect(textView.textContainer?.widthTracksTextView == false)
        #expect(scrollView?.hasHorizontalScroller == true)
        controller.setWrapsLines(true)
        #expect(textView.textContainer?.widthTracksTextView == true)
        #expect(scrollView?.hasHorizontalScroller == false)
    }

    @Test func theUnwrappedFrameCoversALongLine() async throws {
        await show("a\n" + longLine)
        controller.setWrapsLines(false)
        try expectFrameCoversUsedBounds()
    }

    @Test func aLoadWhileUnwrappedSizesTheFrameToTheLine() async throws {
        controller.setWrapsLines(false)
        await show(longLine)
        try expectFrameCoversUsedBounds()
    }

    @Test func unwrappedTextIsHitTestableBesideTheRuler() async throws {
        await show("a\n" + longLine)
        controller.setWrapsLines(false)
        let scrollView = try #require(scrollView)
        let ruler = try #require(scrollView.verticalRulerView)
        let besideRuler = NSPoint(x: ruler.ruleThickness + 1, y: scrollView.bounds.midY)
        let hit = window.contentView?.superview?.hitTest(scrollView.convert(besideRuler, to: nil))
        #expect(hit === textView)
    }

    @Test func togglingKeepsTheSelection() async {
        await show("abcdef\n" + longLine)
        let selection = NSRange(location: 3, length: 2)
        textView.setSelectedRange(selection)
        controller.setWrapsLines(false)
        #expect(textView.selectedRange() == selection)
        controller.setWrapsLines(true)
        #expect(textView.selectedRange() == selection)
    }

    @Test func unwrappingNeverSwitchesToTextKit1() async {
        let switches = SwitchCount()
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification,
            object: textView, queue: nil
        ) { _ in switches.add() }
        defer { NotificationCenter.default.removeObserver(observer) }
        await show("a\n" + longLine)
        controller.setWrapsLines(false)
        window.displayIfNeeded()
        #expect(textView.textLayoutManager != nil)
        #expect(switches.value == 0)
    }
}
