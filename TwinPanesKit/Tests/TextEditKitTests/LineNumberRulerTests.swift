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

private struct UnreadableBytes: ByteReading {
    let length: UInt64 = 4
    func read(_ range: Range<UInt64>) throws -> Data {
        throw ByteSourceError.readFailed(offset: 0, errno: EIO)
    }
}

private final class SwitchCount: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}

@MainActor
struct LineNumberRulerTests {
    private static let windowSize = NSSize(width: 400, height: 300)
    private static let largeLineCount = 200_000
    /// A window shows about 20 lines; the bound leaves room for taller windows and
    /// estimated layout, and is far below the line count.
    private static let visibleFragmentBound = 100
    private static let minimumTextInkColors = 16

    let controller = TextModeViewController()
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: windowSize),
        styleMask: [.titled], backing: .buffered, defer: false)

    init() { window.isReleasedWhenClosed = false }

    private var scrollView: NSScrollView? { controller.view as? NSScrollView }
    private var ruler: LineNumberRuler? { scrollView?.verticalRulerView as? LineNumberRuler }

    /// Installs the ruler by hand; the text view controller doesn't do it yet.
    private func installRuler() {
        window.contentViewController = controller
        guard let scrollView else { return }
        scrollView.verticalRulerView = LineNumberRuler(
            textView: controller.textView, scrollView: scrollView)
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
    }

    private func giveRulerTheLoadedLines() {
        var lineStarts: LineStarts?
        if case .loaded(let loaded) = controller.loadState { lineStarts = loaded.lineStarts }
        ruler?.lineStarts = lineStarts
    }

    private func show(_ text: String) async {
        installRuler()
        window.setContentSize(Self.windowSize)
        await controller.load(MemoryBytes(data: Data(text.utf8)))
        giveRulerTheLoadedLines()
        window.layoutIfNeeded()
        window.displayIfNeeded()
    }

    private func numbers() -> [Int] { ruler?.visibleLabels().map(\.number) ?? [] }

    private func lines(_ count: Int) -> String {
        (1...count).map { "line \($0)" }.joined(separator: "\n")
    }

    @Test func numbersStartAtOneAndRunInOrder() async {
        await show("a\nb\nc")
        defer { window.close() }
        #expect(numbers() == [1, 2, 3])
    }

    @Test func aWrappedLineHasOneNumber() async {
        await show(String(repeating: "wide ", count: 100) + "\nnext")
        defer { window.close() }
        #expect(numbers() == [1, 2])
    }

    @Test func emptyFileShowsOne() async {
        await show("")
        defer { window.close() }
        #expect(numbers() == [1])
    }

    @Test func finalLineEndingGivesTheEmptyLastLineANumber() async {
        await show("a\nb\n")
        defer { window.close() }
        #expect(numbers() == [1, 2, 3])
    }

    @Test func scrolledWindowIsNumberedFromItsFirstVisibleLine() async throws {
        await show(lines(300))
        defer { window.close() }
        let textView = controller.textView
        let target = (lines(300) as NSString).range(of: "line 200")
        textView.scrollRangeToVisible(NSRange(location: target.location, length: 0))
        window.layoutIfNeeded()
        let shown = numbers()
        let first = try #require(shown.first)
        #expect(first > 1)
        #expect(shown.contains(200))
        #expect(shown == Array(first..<(first + shown.count)))
    }

    @Test func thicknessGrowsWhenTheLineCountGainsADigit() async {
        await show(lines(10))
        defer { window.close() }
        let shortThickness = ruler?.ruleThickness ?? 0
        await controller.load(MemoryBytes(data: Data(lines(10_000).utf8)))
        giveRulerTheLoadedLines()
        #expect((ruler?.ruleThickness ?? 0) > shortThickness)
    }

    @Test func rulerDrawsNothingBeforeTheTextIsLoaded() {
        installRuler()
        defer { window.close() }
        #expect(ruler?.visibleLabels().isEmpty == true)
    }

    @Test func rulerDrawsNothingAfterAFailedLoad() async {
        await show("a\nb")
        defer { window.close() }
        await controller.load(UnreadableBytes())
        giveRulerTheLoadedLines()
        #expect(ruler?.visibleLabels().isEmpty == true)
    }

    @Test func rulerIsClippedToItsOwnStrip() async {
        await show(lines(20))
        defer { window.close() }
        #expect(ruler?.clipsToBounds == true)
        #expect(ruler?.frame.width == ruler?.ruleThickness)
    }

    @Test func textRightOfTheRulerIsHitTestableAndDrawn() async throws {
        await show(lines(20))
        defer { window.close() }
        let scrollView = try #require(scrollView)
        let ruler = try #require(ruler)
        let probe = NSPoint(x: ruler.frame.maxX + 20, y: 10)
        let hit = scrollView.hitTest(scrollView.convert(probe, to: scrollView.superview))
        #expect(hit?.isDescendant(of: controller.textView) == true)
        #expect(
            distinctColors(in: scrollView, rightOf: ruler.ruleThickness)
                >= Self.minimumTextInkColors)
    }

    /// How many distinct colors the composited scroll view shows right of `rulerWidth`:
    /// anti-aliased text draws many shades, a covered or blank area a few.
    private func distinctColors(in scrollView: NSScrollView, rightOf rulerWidth: CGFloat) -> Int {
        guard let layer = scrollView.layer else { return 0 }
        let width = Int(layer.bounds.width)
        let height = Int(layer.bounds.height)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let pixels = context.data?.assumingMemoryBound(to: UInt32.self)
        else { return 0 }
        layer.render(in: context)
        let pixelsPerRow = context.bytesPerRow / MemoryLayout<UInt32>.size
        var colors = Set<UInt32>()
        for row in 0..<height {
            for column in Int(rulerWidth.rounded(.up))..<width {
                colors.insert(pixels[row * pixelsPerRow + column])
            }
        }
        return colors.count
    }

    @Test func largeFileWalksOnlyTheVisibleFragments() async {
        await show(lines(Self.largeLineCount))
        defer { window.close() }
        #expect(!numbers().isEmpty)
        #expect((ruler?.enumeratedFragmentCount ?? .max) < Self.visibleFragmentBound)
    }

    @Test func rulerNeverSwitchesToTextKit1() async {
        let switches = SwitchCount()
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification,
            object: controller.textView, queue: nil
        ) { _ in switches.add() }
        defer { NotificationCenter.default.removeObserver(observer) }
        await show(lines(50))
        defer { window.close() }
        _ = ruler?.visibleLabels()
        window.displayIfNeeded()
        #expect(controller.textView.textLayoutManager != nil)
        #expect(switches.value == 0)
    }
}
