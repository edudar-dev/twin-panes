import AppKit
import Testing

@testable import TextEditKit

/// Find All's highlights in the text view (docs/spec/editors.md#in-file-find-and-replace).
@MainActor
struct TextModeHighlightTests {
    private func highlightedRanges(in fixture: WindowFixture) -> [NSRange] {
        guard let layout = fixture.textView.textLayoutManager,
            let content = layout.textContentManager
        else { return [] }
        var ranges: [NSRange] = []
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

    @Test func selectingSelectsTheUnits() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.select(units: 6..<11)
        #expect(fixture.controller.selectedUnits == 6..<11)
    }
}
