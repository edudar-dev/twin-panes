import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

@MainActor
private final class SelectionCallLog {
    var calls: [Bool] = []
}

@MainActor
private final class EditAnnouncements {
    var count = 0
}

extension WindowFixture {
    func select(_ location: Int, length: Int = 0) {
        textView.setSelectedRange(NSRange(location: location, length: length))
    }
}

/// What applying a window keeps and doesn't announce (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeWindowPreservedTests {
    // MARK: Selection

    private static let selectionFile = utf8("aaa\nbbb\nccc\n")
    private static let selectionEdit: Range<UInt64> = 4..<7
    private static let selectionReplacement = utf8("BBBBB")

    private func applySelectionEdit(selecting selection: NSRange) async throws -> NSRange {
        let fixture = try await WindowFixture(Self.selectionFile)
        fixture.select(selection.location, length: selection.length)
        try fixture.edit(Self.selectionEdit, with: Self.selectionReplacement)
        #expect(try await fixture.applyCurrent())
        return fixture.textView.selectedRange()
    }

    @Test func selectionBeforeTheWindowStays() async throws {
        let selection = try await applySelectionEdit(selecting: NSRange(location: 1, length: 2))
        #expect(selection == NSRange(location: 1, length: 2))
    }

    @Test func selectionAfterTheWindowShiftsByTheLengthChange() async throws {
        let selection = try await applySelectionEdit(selecting: NSRange(location: 9, length: 2))
        #expect(selection == NSRange(location: 11, length: 2))
    }

    @Test func caretInsideTheWindowMovesToItsStart() async throws {
        let selection = try await applySelectionEdit(selecting: NSRange(location: 6, length: 0))
        #expect(selection == NSRange(location: 4, length: 0))
    }

    @Test func selectionAcrossTheWindowKeepsItsEnds() async throws {
        let selection = try await applySelectionEdit(selecting: NSRange(location: 2, length: 8))
        #expect(selection == NSRange(location: 2, length: 10))
    }

    // MARK: Scrolling

    private static let longFile = utf8(
        (0..<300).map { "line number \($0) has some text\n" }.joined())

    private func scrolledFixture() async throws -> (WindowFixture, CGPoint) {
        let fixture = try await WindowFixture(Self.longFile)
        let clip = try #require((fixture.controller.view as? NSScrollView)?.contentView)
        // Vertically only: the view rests left of zero, beside the line numbers, and AppKit
        // moves a clip scrolled anywhere else back there when it next tiles.
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: 1_000))
        fixture.window.layoutIfNeeded()
        return (fixture, clip.bounds.origin)
    }

    @Test(arguments: [0, 299]) func scrollPositionStaysWhenTheWindowIsOffScreen(
        line: Int
    ) async throws {
        let (fixture, origin) = try await scrolledFixture()
        let start = UInt64(Self.longFile.count / 300 * line)
        try fixture.edit(start..<(start + 4), with: utf8("LINE"))

        #expect(try await fixture.applyCurrent())
        let clip = try #require((fixture.controller.view as? NSScrollView)?.contentView)
        #expect(clip.bounds.origin == origin)
    }

    // MARK: What doesn't happen

    @Test func neitherEditCallbackHearsOfTheChange() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.canEdit = true
        let announced = EditAnnouncements()
        fixture.controller.onEdit = { [announced] _ in
            announced.count += 1
            return true
        }
        fixture.controller.onMultiEdit = { [announced] _ in
            announced.count += 1
            return true
        }
        try fixture.edit(6..<7, with: utf8("B"))

        #expect(try await fixture.applyCurrent())
        #expect(announced.count == 0)
    }

    @Test func viewStaysEditableAndLoadedOnTextKitTwo() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.canEdit = true
        try fixture.edit(6..<7, with: utf8("B"))

        #expect(try await fixture.applyCurrent())
        #expect(fixture.textView.isEditable)
        #expect(fixture.loaded != nil)
        #expect(fixture.textView.textLayoutManager != nil)
    }

    @Test func selectionCallbackSeesIndexesThatMatchTheStorage() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.select(8)
        let consistent = SelectionCallLog()
        fixture.controller.onSelectionChange = { [controller = fixture.controller] in
            let isConsistent: Bool
            if case .loaded(let loaded) = controller.loadState {
                isConsistent =
                    loaded.byteMap.unitCount == controller.textView.textStorage?.length
                    && loaded.lineStarts == LineStarts(controller.textView.string)
            } else {
                isConsistent = false
            }
            consistent.calls.append(isConsistent)
        }
        try fixture.edit(6..<12, with: utf8("x\ny\nz\n"))

        #expect(try await fixture.applyCurrent())
        let calls = consistent.calls
        #expect(!calls.isEmpty)
        #expect(!calls.contains(false))
    }
}
