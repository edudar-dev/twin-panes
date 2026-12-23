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

    /// Rebuilding the fragments must not move the text under the scroll origin, wrapped or not.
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
        fixture.controller.highlight([target.location..<(target.location + 4)])
        fixture.window.layoutIfNeeded()
        #expect(try firstVisibleUnit() == before)
        fixture.controller.clearHighlights()
        fixture.window.layoutIfNeeded()
        #expect(try firstVisibleUnit() == before)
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
