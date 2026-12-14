import AppKit
import Foundation
import Testing

@testable import EditorKit
@testable import TextEditKit

/// The text view decodes bytes again after an edit only when it joined placeholders
/// (D70, D71, docs/spec/editors.md#editable-text-mode); ordinary typing keeps its path.
@MainActor
@Suite(.serialized) struct EditorTextDecodeAgainTests {
    private static let validCharacters = "\u{E9}\u{E9}\u{E9}\u{E9}"
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextDecodeAgainTests-\(UUID().uuidString).txt")

    private func showText(of bytes: Data) async throws -> (EditorItem, TextModeViewController) {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        return (item, try #require(item.controller.textController))
    }

    @Test func typingInPlainTextDecodesNothingAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let (item, text) = try await showText(of: Data((Self.validCharacters + "\n").utf8))
        text.textView.setSelectedRange(NSRange(location: 2, length: 0))
        text.textView.insertText("x", replacementRange: Self.insertAtSelection)
        text.textView.deleteBackward(nil)
        await item.finishTextLoad()
        #expect(text.neighbourhoodDecodeCount == 0)
    }

    @Test func deletingBetweenPlaceholdersDecodesTheNeighbourhoodOnce() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data(Self.validCharacters.utf8) + Data([0xE2, 0x82, 0x78, 0x82])
        let (item, text) = try await showText(of: bytes)
        text.textView.setSelectedRange(
            NSRange(location: Self.validCharacters.utf16.count + 2, length: 1))
        text.textView.deleteBackward(nil)
        await item.finishTextLoad()
        #expect(text.neighbourhoodDecodeCount == 1)
    }

    @Test func theDecodeAgainIsNotAnotherUndoStep() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let prefix = Data(Self.validCharacters.utf8)
        let (item, text) = try await showText(of: prefix + Data([0xE2, 0x82, 0x78, 0x82]))
        text.textView.setSelectedRange(
            NSRange(location: Self.validCharacters.utf16.count + 2, length: 1))
        text.textView.deleteBackward(nil)
        await item.finishTextLoad()
        item.undoInText()
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == prefix + Data([0xE2, 0x82, 0x78, 0x82]))
        #expect(!item.canUndo)
    }

    @Test func theCaretKeepsItsByteAtTheStartOfTheJoinedCharacter() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data(Self.validCharacters.utf8) + Data([0xE2, 0x82, 0x78, 0x82])
        let (item, text) = try await showText(of: bytes)
        text.textView.setSelectedRange(
            NSRange(location: Self.validCharacters.utf16.count + 3, length: 0))
        text.textView.deleteBackward(nil)
        #expect(
            text.textView.selectedRange()
                == NSRange(location: Self.validCharacters.utf16.count, length: 0))
    }
}
