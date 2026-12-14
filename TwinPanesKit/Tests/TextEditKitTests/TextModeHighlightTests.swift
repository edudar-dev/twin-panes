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

    @Test func selectingSelectsTheUnits() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.select(units: 6..<11)
        #expect(fixture.controller.selectedUnits == 6..<11)
    }
}
