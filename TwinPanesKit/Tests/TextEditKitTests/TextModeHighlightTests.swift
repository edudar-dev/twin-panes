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
