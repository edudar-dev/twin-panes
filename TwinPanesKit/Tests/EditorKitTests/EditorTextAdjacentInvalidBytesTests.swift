import AppKit
import Foundation
import Testing

@testable import EditorKit

/// Bytes that were invalid on their own can become one character when an edit removes
/// what separated them; the text view must then show that character, as a fresh load
/// does (D70, D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextAdjacentInvalidBytesTests {
    /// Valid multi-byte characters, enough that the file is detected as UTF-8 although the
    /// bytes after them are not valid (`EncodingDetector`, D-b rule 3: more valid sequences
    /// than invalid bytes).
    private static let validCharacters = "\u{E9}\u{E9}\u{E9}\u{E9}"
    /// E2 82 starts a three-byte character that 78 interrupts; the final 82 ends it once
    /// 78 is gone.
    private static let interruptedCharacter = Data([0xE2, 0x82, 0x78, 0x82])
    private static let interruptingCharacter = NSRange(
        location: validCharacters.utf16.count + 2, length: 1)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextAdjacentInvalidBytesTests-\(UUID().uuidString).txt")

    @Test func deletingTheByteBetweenTwoInvalidFragmentsShowsThemAsOneCharacter() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let prefix = Data(Self.validCharacters.utf8)
        try (prefix + Self.interruptedCharacter).write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        textView.setSelectedRange(Self.interruptingCharacter)
        textView.deleteBackward(nil)
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == prefix + Data([0xE2, 0x82, 0x82]))
        #expect(textView.string == Self.validCharacters + "\u{2082}")
    }
}
