import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// The counts of line endings follow what edits and windows do to the text, so Return and
/// the final line ending use the file's ending as it is now (D72, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeLineEndingCountsTests {
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)

    @Test func aWindowThatTurnsLineFeedsIntoCRLFsUpdatesTheCounts() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        try fixture.edit(0..<UInt64(windowLines.utf8.count), with: utf8("alpha\r\nbravo\r\n"))
        #expect(try await fixture.applyCurrent())
        let counts = try #require(fixture.loaded).lineEndings
        #expect(counts == LineEndingCounts(lf: 0, crlf: 2, cr: 0))
        #expect(counts == LineEndingCounts(counting: try fixture.freshDecode().text.utf16))
    }

    @Test func aWindowThatCutsACRLFPairKeepsTheCountsExact() async throws {
        let fixture = try await WindowFixture(utf8("a\r\nb\r\nc\r\n"))
        try fixture.edit(2..<3, with: [])
        #expect(try await fixture.applyCurrent())
        let counts = try #require(fixture.loaded).lineEndings
        #expect(counts == LineEndingCounts(counting: try fixture.freshDecode().text.utf16))
    }

    @Test func typingAReturnIntoATextWithNoEndingsCountsIt() async throws {
        let fixture = try await WindowFixture(utf8("ab"))
        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        fixture.textView.setSelectedRange(NSRange(location: 1, length: 0))
        fixture.textView.insertText("\n", replacementRange: Self.insertAtSelection)
        #expect(try #require(fixture.loaded).lineEndings == LineEndingCounts(lf: 1))
    }

    @Test func typingAtTheEndCountsTheFinalLineEndingItAdds() async throws {
        let fixture = try await WindowFixture(utf8("a\r\nb"))
        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        fixture.textView.setSelectedRange(NSRange(location: 4, length: 0))
        fixture.textView.insertText("x", replacementRange: Self.insertAtSelection)
        #expect(fixture.storageText == "a\r\nbx\r\n")
        #expect(try #require(fixture.loaded).lineEndings == LineEndingCounts(crlf: 2))
    }

    @Test func returnFollowsTheEndingTheFileHasNow() async throws {
        let fixture = try await WindowFixture(utf8("a\nb"))
        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        fixture.textView.setSelectedRange(NSRange(location: 3, length: 0))
        // Two CRLFs typed in make the file mostly CRLF.
        fixture.textView.insertText("\r\n\r\n", replacementRange: Self.insertAtSelection)
        fixture.textView.setSelectedRange(NSRange(location: 0, length: 0))
        _ = fixture.controller.textView(
            fixture.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(fixture.storageText.hasPrefix("\r\na\n"))
    }
}
