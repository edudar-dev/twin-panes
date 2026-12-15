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

        let rendered = try renderedAttributes(in: view)
        #expect(rendered.colored.contains(integersIn: heading.location..<NSMaxRange(heading)))
        #expect(rendered.found.contains(integersIn: selection.location..<NSMaxRange(selection)))
        #expect(view.selectedRange == selection)
        #expect(
            view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                == .textColor)
    }

    /// The foreground color of each unit of the shown text, as rendered.
    private func foregrounds(in view: NSTextView) throws -> [Int: NSColor] {
        draw(view)
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        var colors: [Int: NSColor] = [:]
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, range in
            let start = content.offset(from: layout.documentRange.location, to: range.location)
            let end = content.offset(from: layout.documentRange.location, to: range.endLocation)
            if let color = attributes[.foregroundColor] as? NSColor {
                for unit in start..<end { colors[unit] = color }
            }
            return true
        }
        return colors
    }

    @Test func syntaxColorsNeverPaintOverFindHighlightText() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        fixture.controller.setMarkdownSourceHighlighting(true)
        fixture.controller.highlight([2..<5])
        await fixture.controller.finishMarkdownHighlighting()

        let colors = try foregrounds(in: fixture.textView)
        for unit in 2..<5 {
            #expect(colors[unit] == TextModeViewController.findHighlightText)
        }
        #expect(colors[0] != nil && colors[0] != TextModeViewController.findHighlightText)
    }

    /// Without highlights, leaving Markdown must not rebuild every text fragment.
    @Test func leavingMarkdownSourceWithoutHighlightsLeavesTheFragmentsAlone() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        fixture.controller.setMarkdownSourceHighlighting(true)
        await fixture.controller.finishMarkdownHighlighting()
        let layout = try #require(fixture.textView.textLayoutManager)
        layout.textViewportLayoutController.layoutViewport()
        let before = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        fixture.controller.setMarkdownSourceHighlighting(false)
        layout.textViewportLayoutController.layoutViewport()
        let after = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        #expect(before === after)
    }

    /// A Find All without matches, on a view with no highlights, must not rebuild the fragments.
    @Test func highlightingNothingLeavesTheFragmentsAlone() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        let layout = try #require(fixture.textView.textLayoutManager)
        layout.textViewportLayoutController.layoutViewport()
        let before = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        fixture.controller.highlight([])
        layout.textViewportLayoutController.layoutViewport()
        let after = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        #expect(before === after)
    }

    /// Running Find All again with the same matches must not rebuild the fragments.
    @Test func highlightingTheSameMatchesAgainLeavesTheFragmentsAlone() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        fixture.controller.highlight([2..<5])
        let layout = try #require(fixture.textView.textLayoutManager)
        layout.textViewportLayoutController.layoutViewport()
        let before = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        fixture.controller.highlight([2..<5])
        layout.textViewportLayoutController.layoutViewport()
        let after = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        #expect(before === after)
    }

    @Test func leavingMarkdownSourceKeepsTheFindHighlightText() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nA **bold** word.\n"))
        fixture.controller.setMarkdownSourceHighlighting(true)
        fixture.controller.highlight([2..<5])
        await fixture.controller.finishMarkdownHighlighting()
        fixture.controller.setMarkdownSourceHighlighting(false)

        let colors = try foregrounds(in: fixture.textView)
        for unit in 2..<5 {
            #expect(colors[unit] == TextModeViewController.findHighlightText)
        }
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
        let rendered = try renderedAttributes(in: fixture.textView)
        let code = (latest as NSString).range(of: "`x`")
        #expect(rendered.colored == IndexSet(integersIn: code.location..<NSMaxRange(code)))
    }

    @Test func scrollingPaintsAClippedCodeBlockAndLaterHeading() async throws {
        let codeLine = "let value = 1\n"
        let halfBlock = String(repeating: codeLine, count: 70)
        let heading = "# Later heading"
        let source = "```\n" + halfBlock + halfBlock + "```\n\n" + heading + "\n"
        let fixture = try await WindowFixture(utf8(source))
        fixture.controller.setMarkdownSourceHighlighting(true)
        await fixture.controller.finishMarkdownHighlighting()
        let view = fixture.textView
        // TextKit only revalidates fragments it lays out again, so a scrolled-to fragment
        // that was already laid out keeps what it had. Without the validator, the
        // viewport refresh must paint the scrolled-to range on its own.
        view.textLayoutManager?.renderingAttributesValidator = nil

        let middle = ("```\n" + halfBlock).utf16.count
        await scroll(fixture, to: NSRange(location: middle, length: codeLine.utf16.count))
        let code = try renderedAttributes(in: view)
        #expect(code.viewport.contains(middle))
        #expect(code.colored.contains(integersIn: middle..<(middle + codeLine.utf16.count - 1)))

        let later = (source as NSString).range(of: heading)
        await scroll(fixture, to: later)
        let end = try renderedAttributes(in: view)
        #expect(end.viewport.contains(later.location))
        #expect(end.colored.contains(integersIn: later.location..<NSMaxRange(later)))
    }

    /// Scrolls, lays out the new viewport and waits for the refresh that paints it.
    private func scroll(_ fixture: WindowFixture, to range: NSRange) async {
        fixture.textView.scrollRangeToVisible(range)
        draw(fixture.textView)
        await fixture.controller.finishMarkdownHighlighting()
    }

    private func renderedAttributes(
        in view: NSTextView
    ) throws -> (
        colored: IndexSet, found: IndexSet, viewport: Range<Int>
    ) {
        draw(view)
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let viewport = try #require(layout.textViewportLayoutController.viewportRange)
        func units(_ range: NSTextRange) -> Range<Int> {
            let start = content.offset(from: layout.documentRange.location, to: range.location)
            let end = content.offset(from: layout.documentRange.location, to: range.endLocation)
            return start..<end
        }
        var colored = IndexSet()
        var found = IndexSet()
        layout.enumerateRenderingAttributes(from: viewport.location, reverse: false) {
            _, attributes, range in
            if attributes[.foregroundColor] != nil { colored.insert(integersIn: units(range)) }
            if attributes[.backgroundColor] != nil { found.insert(integersIn: units(range)) }
            return true
        }
        return (colored, found, units(viewport))
    }

    private func draw(_ view: NSTextView) {
        let rect = view.visibleRect
        if let image = view.bitmapImageRepForCachingDisplay(in: rect) {
            view.cacheDisplay(in: rect, to: image)
        }
    }
}
