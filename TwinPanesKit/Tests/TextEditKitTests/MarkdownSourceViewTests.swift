import AppKit
import Testing

@testable import TextEditKit

@MainActor
struct MarkdownSourceViewTests {
    @Test func stylingLeavesStorageSelectionAndFindBackgroundAlone() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        let view = fixture.textView
        let heading = NSRange(location: 0, length: "# Heading".utf16.count)
        let selection = NSRange(location: 2, length: 2)
        view.setSelectedRange(selection)
        fixture.controller.setMarkdownSourceHighlighting(true)
        fixture.controller.highlight([2..<4])
        await fixture.controller.finishMarkdownHighlighting()

        let layout = try #require(view.textLayoutManager)
        draw(view)
        var colored = IndexSet()
        var found = IndexSet()
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) {
            _, attributes, range in
            if let content = layout.textContentManager {
                let start = content.offset(from: layout.documentRange.location, to: range.location)
                let end = content.offset(from: layout.documentRange.location, to: range.endLocation)
                if attributes[.foregroundColor] != nil { colored.insert(integersIn: start..<end) }
                if attributes[.backgroundColor] != nil { found.insert(integersIn: start..<end) }
            }
            return true
        }
        #expect(colored.contains(integersIn: heading.location..<NSMaxRange(heading)))
        #expect(found.contains(integersIn: selection.location..<NSMaxRange(selection)))
        #expect(view.selectedRange == selection)
        #expect(
            view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                == .textColor)
    }

    @Test func anOlderParseNeverPaintsItsRangesOverNewText() async throws {
        let initial = "# Heading\n"
        let latest = "Text `x`.\n"
        let fixture = try await WindowFixture(utf8(initial))
        let gate = DispatchSemaphore(value: 0)
        let (started, events) = AsyncStream<Void>.makeStream()
        let highlighting = MarkdownHighlighting(textView: fixture.textView) { source in
            if source == initial {
                events.yield(())
                events.finish()
                gate.wait()
            }
            return MarkdownSource.tokens(in: source)
        }
        highlighting.schedule()
        var start = started.makeAsyncIterator()
        await start.next()
        highlighting.invalidate()
        fixture.textView.string = latest
        highlighting.schedule()
        gate.signal()
        await highlighting.finish()
        draw(fixture.textView)

        let layout = try #require(fixture.textView.textLayoutManager)
        let content = try #require(layout.textContentManager)
        var colorStarts: [Int] = []
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) {
            _, attributes, range in
            if attributes[.foregroundColor] != nil {
                colorStarts.append(
                    content.offset(from: layout.documentRange.location, to: range.location))
            }
            return true
        }
        #expect(colorStarts == ["Text ".utf16.count])
    }

    private func draw(_ view: NSTextView) {
        let rect = view.visibleRect
        if let image = view.bitmapImageRepForCachingDisplay(in: rect) {
            view.cacheDisplay(in: rect, to: image)
        }
    }
}
