import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Text › Convert to UTF-8… on an item (D70, D72, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorConvertToUTF8Tests {
    static let text = "caf\u{E9} \u{2019}\nsecond line\n"
    static let utf16LittleEndianMark = Data([0xFF, 0xFE])
    static let loneHighSurrogate = Data([0x00, 0xD8])

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorConvertToUTF8Tests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    func makeItem(_ bytes: Data) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    func windows1252Item() async throws -> EditorItem {
        try await makeItem(
            try #require("caf\u{E9} \u{2019}\nsecond line\n".data(using: .windowsCP1252)))
    }

    func utf16Item(adding extra: Data) async throws -> EditorItem {
        let body = try #require("ab\n".data(using: .utf16LittleEndian))
        return try await makeItem(Self.utf16LittleEndianMark + body + extra)
    }

    @Test func offersWindows1252NamedByItsEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        #expect(item.utf8ConversionOffer == .offered(.windowsLatin1))
    }

    @Test func doesNotOfferUTF8() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data(Self.text.utf8))
        #expect(item.utf8ConversionOffer == .unavailable)
    }

    @Test func doesNotOfferInHex() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        item.setMode(.hex)
        #expect(item.utf8ConversionOffer == .unavailable)
    }

    @Test func refusesUTF16WithALoneSurrogate() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await utf16Item(adding: Self.loneHighSurrogate)
        #expect(item.utf8ConversionOffer == .refused(EditorItem.utf16PlaceholderRefusal))
    }

    @Test func refusesUTF16WithAnOddTrailingByte() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await utf16Item(adding: Data([0x41]))
        #expect(item.utf8ConversionOffer == .refused(EditorItem.utf16PlaceholderRefusal))
    }

    @Test func offersCleanUTF16() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await utf16Item(adding: Data())
        #expect(item.utf8ConversionOffer == .offered(.utf16LittleEndian))
    }

    @Test func conversionRewritesTheBytesAndKeepsTheText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        let shown = item.textView?.string
        item.convertToUTF8()
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == Data((shown ?? "").utf8))
        #expect(item.textView?.string == shown)
        #expect(item.statusText.contains("UTF-8"))
        #expect(item.utf8ConversionOffer == .unavailable)
    }

    @Test func undoReadsTheOldBytesAsWindows1252AgainAndRedoConvertsAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        let original = try item.read(0..<item.length)
        item.convertToUTF8()
        await item.finishTextLoad()
        let converted = try item.read(0..<item.length)
        item.undoInText()
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == original)
        #expect(item.utf8ConversionOffer == .offered(.windowsLatin1))
        item.redoInText()
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == converted)
        #expect(item.utf8ConversionOffer == .unavailable)
    }

    @Test func conversionAllowsTypingWhatTheEncodingCouldNotHold() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        item.convertToUTF8()
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.insertText("\u{1F600}", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.string.hasPrefix("\u{1F600}"))
    }

    @Test func conversionOfACleanUTF16FileDropsItsMark() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await utf16Item(adding: Data())
        item.convertToUTF8()
        await item.finishTextLoad()
        #expect(try item.read(0..<item.length) == Data("ab\n".utf8))
    }
}
