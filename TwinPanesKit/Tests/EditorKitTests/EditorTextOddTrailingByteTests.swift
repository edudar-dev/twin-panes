import AppKit
import Foundation
import Testing

@testable import EditorKit

/// Typing after an odd trailing byte of a UTF-16 file changes the alignment of the bytes
/// typed: the first typed byte completes the odd byte's code unit. The text view must show
/// what a fresh load of the new bytes shows (D70, D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextOddTrailingByteTests {
    private static let byteOrderMark: [UInt8] = [0xFF, 0xFE]
    private static let lowercaseA: [UInt8] = [0x61, 0x00]
    private static let oddTrailingByte: UInt8 = 0x62
    private static let placeholder = "\u{FFFD}"

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextOddTrailingByteTests-\(UUID().uuidString).txt")

    @Test func typingAfterAnOddTrailingByteShowsTheRealignedUnits() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(Self.byteOrderMark + Self.lowercaseA + [Self.oddTrailingByte]).write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        #expect(textView.string == "a" + Self.placeholder)
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        textView.insertText("\u{E9}", replacementRange: NSRange(location: NSNotFound, length: 0))
        await item.finishTextLoad()
        // 62 E9 and 00 0A are the units U+E962 and U+0A00; the last 00 is odd.
        #expect(
            try item.read(0..<item.length)
                == Data([0xFF, 0xFE, 0x61, 0x00, 0x62, 0xE9, 0x00, 0x0A, 0x00]))
        #expect(textView.string == "a\u{E962}\u{0A00}" + Self.placeholder)
    }
}
