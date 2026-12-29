import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

/// Find All's highlights in the text view (docs/spec/editors.md#in-file-find-and-replace).
@MainActor
struct TextModeHighlightTests {
    private func highlightedRanges(in fixture: WindowFixture) -> [NSRange] {
        guard let layout = fixture.textView.textLayoutManager,
            let content = layout.textContentManager
        else { return [] }
        var ranges: [NSRange] = []
        // TextKit asks the validator for the highlights as it lays the viewport out.
        layout.textViewportLayoutController.layoutViewport()
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, range in
            if attributes[.backgroundColor] != nil {
                let start = content.offset(
                    from: layout.documentRange.location, to: range.location)
                ranges.append(
                    NSRange(
                        location: start,
                        length: content.offset(from: range.location, to: range.endLocation)))
            }
            return true
        }
        return ranges
    }

    @Test func highlightingSetsARenderingAttributeOverTheMatches() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5, 6..<11])
        #expect(fixture.controller.highlightedUnits == [0..<5, 6..<11])
        #expect(
            highlightedRanges(in: fixture) == [
                NSRange(location: 0, length: 5), NSRange(location: 6, length: 5),
            ])
    }

    /// The foreground colors of the text rendering attributes over the highlighted ranges.
    private func highlightForegrounds(in fixture: WindowFixture) -> [NSColor] {
        guard let layout = fixture.textView.textLayoutManager else { return [] }
        var colors: [NSColor] = []
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, _ in
            if attributes[.backgroundColor] != nil,
                let color = attributes[.foregroundColor] as? NSColor
            {
                colors.append(color)
            }
            return true
        }
        return colors
    }

    private func luminance(_ color: NSColor) -> Double {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(channel)
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }

    private func contrastRatio(_ first: NSColor, _ second: NSColor) -> Double {
        let (high, low) = (
            max(luminance(first), luminance(second)), min(luminance(first), luminance(second))
        )
        return (high + 0.05) / (low + 0.05)
    }

    /// WCAG AA for normal text.
    private static let minimumContrastRatio = 4.5

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func highlightedTextContrastsWithTheHighlightInBothAppearances(
        _ name: NSAppearance.Name
    ) async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.window.appearance = NSAppearance(named: name)
        fixture.controller.highlight([0..<5, 6..<11])
        let foregrounds = highlightForegrounds(in: fixture)
        #expect(foregrounds.count == 2)
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            for foreground in foregrounds {
                #expect(
                    contrastRatio(foreground, NSColor.findHighlightColor)
                        >= Self.minimumContrastRatio)
            }
        }
    }

    @Test func clearingRemovesTheHighlightForegroundToo() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5])
        fixture.controller.clearHighlights()
        #expect(highlightForegrounds(in: fixture).isEmpty)
        let layout = try #require(fixture.textView.textLayoutManager)
        var foregroundSeen = false
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, _ in
            if attributes[.foregroundColor] != nil { foregroundSeen = true }
            return true
        }
        #expect(!foregroundSeen)
    }

    @Test func highlightingLeavesTheStorageAlone() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5])
        let stored = fixture.textView.textStorage?.attribute(
            .backgroundColor, at: 0, effectiveRange: nil)
        #expect(stored == nil)
    }

    @Test func clearingRemovesTheHighlights() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5])
        fixture.controller.clearHighlights()
        #expect(fixture.controller.highlightedUnits.isEmpty)
        #expect(highlightedRanges(in: fixture).isEmpty)
    }

    @Test func highlightingAgainReplacesThePreviousHighlights() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5])
        fixture.controller.highlight([6..<11])
        #expect(highlightedRanges(in: fixture) == [NSRange(location: 6, length: 5)])
    }

    /// TextKit draws a fragment from cached layers until its layout is rebuilt, and a rebuild
    /// asks the validator again; the highlights must come from there, not only from a one-off
    /// `addRenderingAttribute`.
    @Test func highlightsAreRepaintedWhenTextKitRevalidatesTheFragments() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.highlight([0..<5, 6..<11])
        let layout = try #require(fixture.textView.textLayoutManager)
        layout.removeRenderingAttribute(.backgroundColor, for: layout.documentRange)
        let storage = try #require(fixture.textView.textStorage)
        storage.beginEditing()
        storage.edited(
            .editedAttributes, range: NSRange(location: 0, length: storage.length),
            changeInLength: 0)
        storage.endEditing()
        layout.textViewportLayoutController.layoutViewport()
        #expect(
            highlightedRanges(in: fixture) == [
                NSRange(location: 0, length: 5), NSRange(location: 6, length: 5),
            ])
    }

    /// Changing or clearing highlights must keep the existing layout fragments and scroll
    /// origin intact without rebuilding the document, wrapped or not (#185).
    @Test(arguments: [true, false])
    func changingHighlightsKeepsTheVisibleTextInPlace(wraps: Bool) async throws {
        let lines = (0..<5_000).map { "line \($0) with some words to wrap around" }
        let fixture = try await WindowFixture(utf8(lines.joined(separator: "\n") + "\n"))
        fixture.controller.setWrapsLines(wraps)
        let view = fixture.textView
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let target = (fixture.storageText as NSString).range(of: "line 3000 ")
        view.scrollRangeToVisible(NSRange(location: target.location, length: 1))
        view.scrollRangeToVisible(NSRange(location: target.location + 2_000, length: 1))
        fixture.window.layoutIfNeeded()
        func firstVisibleUnit() throws -> Int {
            let viewport = try #require(layout.textViewportLayoutController.viewportRange)
            return content.offset(from: layout.documentRange.location, to: viewport.location)
        }
        let before = try firstVisibleUnit()
        let viewportBefore = try #require(layout.textViewportLayoutController.viewportRange)
        let fragmentBefore = try #require(layout.textLayoutFragment(for: viewportBefore.location))
        fixture.controller.highlight([target.location..<(target.location + 4)])
        fixture.window.layoutIfNeeded()
        #expect(try firstVisibleUnit() == before)
        let fragmentAfterHighlight = try #require(
            layout.textLayoutFragment(for: viewportBefore.location))
        #expect(fragmentBefore === fragmentAfterHighlight)
        fixture.controller.clearHighlights()
        fixture.window.layoutIfNeeded()
        #expect(try firstVisibleUnit() == before)
        let fragmentAfterClear = try #require(
            layout.textLayoutFragment(for: viewportBefore.location))
        #expect(fragmentBefore === fragmentAfterClear)
    }

    /// TextKit 2 draws each paragraph in its own subview, so updating rendering attributes
    /// without editing storage must mark those subviews for redraw on add and clear (#185).
    @Test func highlightChangesMarkEveryTextSubviewForRedraw() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        let view = fixture.textView
        func drawingViews(under root: NSView) -> [NSView] {
            root.subviews.flatMap { child in
                (child.wantsUpdateLayer ? [] : [child]) + drawingViews(under: child)
            }
        }
        func clearDisplay() {
            fixture.window.displayIfNeeded()
            drawingViews(under: view).forEach { $0.layer?.displayIfNeeded() }
        }
        clearDisplay()
        let views = drawingViews(under: view)
        try #require(!views.isEmpty)
        try #require(views.allSatisfy { $0.layer?.needsDisplay() != true })

        fixture.controller.highlight([0..<5])
        #expect(drawingViews(under: view).allSatisfy { $0.layer?.needsDisplay() == true })

        clearDisplay()
        try #require(drawingViews(under: view).allSatisfy { $0.layer?.needsDisplay() != true })

        fixture.controller.clearHighlights()
        #expect(drawingViews(under: view).allSatisfy { $0.layer?.needsDisplay() == true })
    }

    /// TextKit only revalidates fragments it lays out again, so scrolling back into an
    /// already-laid-out viewport must refresh highlights on its own.
    @Test func scrollingPaintsHighlightsInPreviouslyLaidOutViewport() async throws {
        let lines = (0..<200).map { "line \($0) alpha" }
        let text = lines.joined(separator: "\n") + "\n"
        let fixture = try await WindowFixture(utf8(text))
        fixture.controller.setWrapsLines(false)
        let view = fixture.textView
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let match = (text as NSString).range(of: "line 150 alpha")
        view.scrollRangeToVisible(match)
        fixture.window.layoutIfNeeded()
        view.scrollRangeToVisible(NSRange(location: 0, length: 1))
        fixture.window.layoutIfNeeded()
        // Drop the validator so only the viewport refresh can paint the scrolled-to fragment.
        layout.renderingAttributesValidator = nil
        fixture.controller.highlight([match.location..<(match.location + 8)])
        view.scrollRangeToVisible(match)
        fixture.window.layoutIfNeeded()
        // Let the deferred viewport refresh task run.
        await Task.yield()
        await Task.yield()
        var found = false
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, range in
            if attributes[.backgroundColor] != nil {
                let start = content.offset(from: layout.documentRange.location, to: range.location)
                if start == match.location { found = true }
            }
            return true
        }
        #expect(found)
    }

    /// Clearing highlights after scrolling across viewports must remove the attributes
    /// painted in earlier viewports too, not just the currently visible ones (#185).
    @Test func clearingRemovesHighlightsPaintedInEarlierViewports() async throws {
        let lines = (0..<200).map { "line \($0) alpha" }
        let text = lines.joined(separator: "\n") + "\n"
        let fixture = try await WindowFixture(utf8(text))
        let view = fixture.textView
        let layout = try #require(view.textLayoutManager)
        let first = (text as NSString).range(of: "line 0 alpha")
        let later = (text as NSString).range(of: "line 150 alpha")
        fixture.controller.highlight([
            first.location..<(first.location + 6), later.location..<(later.location + 8),
        ])
        view.scrollRangeToVisible(later)
        fixture.window.layoutIfNeeded()
        fixture.controller.clearHighlights()
        var anyBackground = false
        var anyForeground = false
        layout.enumerateRenderingAttributes(
            from: layout.documentRange.location, reverse: false
        ) { _, attributes, _ in
            if attributes[.backgroundColor] != nil { anyBackground = true }
            if attributes[.foregroundColor] != nil { anyForeground = true }
            return true
        }
        #expect(!anyBackground)
        #expect(!anyForeground)
    }

    /// Clearing highlights with syntax highlighting active must restore syntax foreground
    /// colors immediately in the current viewport and on scroll-back to earlier viewports.
    @Test func clearingHighlightsRestoresSyntaxColorsInCurrentAndEarlierViewports() async throws {
        let body = (0..<180).map { "plain body line \($0)" }.joined(separator: "\n")
        let text = "# Top Heading\n" + body + "\n# Bottom Heading\n"
        let fixture = try await WindowFixture(utf8(text))
        fixture.controller.setSyntaxHighlightMode(.markdown)
        await fixture.controller.finishSyntaxHighlighting()
        let view = fixture.textView
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let ns = text as NSString
        let topMatch = ns.range(of: "Heading")
        let bottomMatch = ns.range(of: "Heading", options: .backwards)

        fixture.controller.highlight([
            topMatch.location..<(topMatch.location + topMatch.length),
            bottomMatch.location..<(bottomMatch.location + bottomMatch.length),
        ])
        view.scrollRangeToVisible(bottomMatch)
        fixture.window.layoutIfNeeded()
        await fixture.controller.finishSyntaxHighlighting()

        func attributes(at offset: Int) -> (background: NSColor?, foreground: NSColor?) {
            var bg: NSColor?
            var fg: NSColor?
            layout.enumerateRenderingAttributes(
                from: layout.documentRange.location, reverse: false
            ) { _, attrs, range in
                let start = content.offset(from: layout.documentRange.location, to: range.location)
                let end = start + content.offset(from: range.location, to: range.endLocation)
                if start <= offset && offset < end {
                    bg = attrs[.backgroundColor] as? NSColor
                    fg = attrs[.foregroundColor] as? NSColor
                    return false
                }
                return true
            }
            return (bg, fg)
        }

        let headingKind = try #require(
            MarkdownSource.tokens(in: "# Top Heading\n").first {
                $0.range.location <= topMatch.location
                    && NSMaxRange($0.range) > topMatch.location
            }?.kind)
        func resolved(_ color: NSColor?) -> NSColor? {
            var rgb: NSColor?
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                rgb = color?.usingColorSpace(.sRGB)
            }
            return rgb
        }
        let headingColor = resolved(StructuredSyntaxPalette.color(for: headingKind, theme: .system))
        let bottomBeforeClear = attributes(at: bottomMatch.location)
        #expect(bottomBeforeClear.background != nil)
        #expect(bottomBeforeClear.foreground == TextModeViewController.findHighlightText)

        fixture.controller.clearHighlights()
        let bottomAfterClear = attributes(at: bottomMatch.location)
        #expect(bottomAfterClear.background == nil)
        #expect(resolved(bottomAfterClear.foreground) == headingColor)

        view.scrollRangeToVisible(topMatch)
        fixture.window.layoutIfNeeded()
        await Task.yield()
        await Task.yield()
        await fixture.controller.finishSyntaxHighlighting()
        let topAfterScroll = attributes(at: topMatch.location)
        #expect(topAfterScroll.background == nil)
        #expect(resolved(topAfterScroll.foreground) == headingColor)
    }

    /// Painting more than 2,000 distinct ranges overflows `paintedHighlightRanges` and
    /// falls back to clearing `documentRange`; clearing must wipe every range and reset the
    /// overflow state for subsequent highlight/clear cycles.
    @Test func clearingAfterOverflowFallsBackToDocumentRangeAndResets() async throws {
        let count = 2_050
        let text = String(repeating: "a ", count: count) + "\n"
        let fixture = try await WindowFixture(utf8(text))
        let layout = try #require(fixture.textView.textLayoutManager)
        let matches = (0..<count).map { ($0 * 2)..<($0 * 2 + 1) }

        fixture.controller.highlight(matches)
        // Ensure every fragment validates so all 2,050 ranges are painted and tracked.
        layout.ensureLayout(for: layout.documentRange)

        func hasAnyHighlightAttribute() -> Bool {
            var seen = false
            layout.enumerateRenderingAttributes(
                from: layout.documentRange.location, reverse: false
            ) { _, attrs, _ in
                if attrs[.backgroundColor] != nil || attrs[.foregroundColor] != nil {
                    seen = true
                    return false
                }
                return true
            }
            return seen
        }

        #expect(hasAnyHighlightAttribute())
        fixture.controller.clearHighlights()
        #expect(!hasAnyHighlightAttribute())

        // Confirm a subsequent normal highlight/clear cycle works after overflow reset.
        fixture.controller.highlight([0..<1])
        layout.textViewportLayoutController.layoutViewport()
        #expect(hasAnyHighlightAttribute())
        fixture.controller.clearHighlights()
        #expect(!hasAnyHighlightAttribute())
    }

    /// Clearing highlights on the first keystroke after Find All must not rebuild
    /// unrelated fragments in an unwrapped file (#185).
    @Test func firstKeystrokeAfterFindAllKeepsUnrelatedFragments() async throws {
        let lines = (0..<500).map { "line \($0) match" }
        let fixture = try await WindowFixture(utf8(lines.joined(separator: "\n") + "\n"))
        fixture.controller.setWrapsLines(false)
        fixture.controller.canEdit = true
        let view = fixture.textView
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let target = (fixture.storageText as NSString).range(of: "line 250 ")
        view.scrollRangeToVisible(target)
        fixture.window.layoutIfNeeded()
        let firstLine = (fixture.storageText as NSString).range(of: "line 250 match")
        let match = (fixture.storageText as NSString).range(of: "match", range: firstLine)
        fixture.controller.highlight([match.location..<(match.location + match.length)])
        let otherRange = (fixture.storageText as NSString).range(of: "line 245 ")
        let otherLocation = try #require(
            content.location(layout.documentRange.location, offsetBy: otherRange.location))
        let otherBefore = try #require(layout.textLayoutFragment(for: otherLocation))

        fixture.controller.onEdit = { _ in true }
        view.insertText("x", replacementRange: NSRange(location: target.location, length: 0))
        #expect(fixture.controller.highlightedUnits.isEmpty)
        let otherAfterLocation = try #require(
            content.location(layout.documentRange.location, offsetBy: otherRange.location))
        let otherAfter = try #require(layout.textLayoutFragment(for: otherAfterLocation))
        #expect(otherBefore === otherAfter)
    }

    @Test func selectingSelectsTheUnits() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.select(units: 6..<11)
        #expect(fixture.controller.selectedUnits == 6..<11)
    }

    @Test func scrollViewFollowsTheThemeSoTheScrollerTrackDoes() async throws {
        let fixture = try await WindowFixture(utf8("text\n"))
        let scrollView = try #require(fixture.textView.enclosingScrollView)
        let harbor = EditorColors(theme: .harbor, overrides: EditorColorOverrides())
        fixture.controller.applyAppearance(font: fixture.controller.editorFont, colors: harbor)
        #expect(scrollView.backgroundColor == harbor.background)
        fixture.controller.applyAppearance(font: fixture.controller.editorFont, colors: .system)
        #expect(scrollView.backgroundColor == .controlBackgroundColor)
    }

    @Test func darkCustomFindHighlightKeepsWhiteTextUnderSyntaxHighlighting() async throws {
        let fixture = try await WindowFixture(utf8("# Heading\n\nBody text with alpha match\n"))
        let darkColors = EditorColors(
            overrides: EditorColorOverrides(findHighlight: EditorRGBColor(hex: 0x102030)))
        fixture.controller.applyAppearance(font: fixture.controller.editorFont, colors: darkColors)
        fixture.controller.setSyntaxHighlightMode(.markdown)
        await fixture.controller.finishSyntaxHighlighting()

        let match = (fixture.storageText as NSString).range(of: "Heading")
        fixture.controller.highlight([match.location..<(match.location + match.length)])
        // Trigger a fresh syntax paint pass to confirm SyntaxHighlighter uses editorColors.findHighlightText.
        fixture.controller.setSyntaxHighlightMode(nil)
        fixture.controller.setSyntaxHighlightMode(.markdown)
        await fixture.controller.finishSyntaxHighlighting()

        let layout = try #require(fixture.textView.textLayoutManager)
        layout.textViewportLayoutController.layoutViewport()
        let foregrounds = highlightForegrounds(in: fixture)
        #expect(!foregrounds.isEmpty)
        for color in foregrounds {
            #expect(color == .white)
        }
    }
}
