import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit
@testable import TwinPanesCore

@MainActor
@Suite(.serialized) struct EditorTextStatusTests {
    /// "héllo", an invalid byte (a placeholder), "wörld", CRLF, "end", LF: LF and CRLF line
    /// endings, so the file is mixed.
    static let fileBytes = Data("héllo".utf8) + Data([0xFF]) + Data("wörld\r\nend\n".utf8)

    final class RecordingHost: WorkspaceHost {
        var messages: [String] = []
        func showStatus(_ message: String) { messages.append(message) }
    }

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextStatusTests-\(UUID().uuidString).txt")

    func makeItem(bytes: Data = fileBytes) throws -> EditorItem {
        try bytes.write(to: url)
        return try EditorItem(url: url)
    }

    func showText(_ item: EditorItem) async -> TextModeViewController? {
        item.setMode(.text)
        await item.finishTextLoad()
        return item.controller.textController
    }

    @Test func textStatusNamesEncodingLineEndingAndSize() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("one\ntwo\n".utf8))
        _ = await showText(item)
        #expect(item.statusText == "Line 1, Column 1 · UTF-8 · LF · Size 8 bytes")
    }

    @Test func textStatusCountsSelectedCharactersIncludingAPlaceholder() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(NSRange(location: 4, length: 3))
        #expect(item.statusText.hasPrefix("Line 1, Column 5 · Selected 3 characters · "))
    }

    @Test func aMixedFileShowsMixed() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = await showText(item)
        #expect(item.statusText.contains("· Mixed ·"))
    }

    @Test func aUTF16FileShowsItsEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data([0xFF, 0xFE, 0x61, 0x00, 0x0A, 0x00]))
        _ = await showText(item)
        #expect(item.statusText == "Line 1, Column 1 · UTF-16 LE · LF · Size 6 bytes")
    }

    @Test func hexStatusKeepsItsOffsetAndHasNoEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = await showText(item)
        item.setMode(.hex)
        #expect(item.statusText.hasPrefix("Offset 0x"))
        #expect(!item.statusText.contains("UTF-8"))
    }

    @Test func textStatusKeepsTheModifiedPart() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        #expect(item.replace(0..<1, with: Data([0x48]), selecting: 0..<1))
        _ = await showText(item)
        #expect(item.statusText.hasSuffix("· Modified"))
    }

    @Test func textStatusKeepsTheReadOnlyPart() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.fileBytes.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let item = try EditorItem(url: url)
        _ = await showText(item)
        #expect(item.statusText.contains("· Read-only: "))
    }

    @Test func movingTheSelectionRefreshesTheStatusLine() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let host = RecordingHost()
        item.host = host
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(NSRange(location: 0, length: 2))
        #expect(host.messages.last?.hasPrefix("Line 1, Column 1 · Selected 2 characters") == true)
    }

    @Test func movingTheCaretToALaterLineShowsItsLineAndColumn() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("one\ntwö\nthree".utf8))
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(NSRange(location: 7, length: 0))
        #expect(item.statusText.hasPrefix("Line 2, Column 4 · UTF-8"))
    }

    @Test func aSelectionReportsTheLineAndColumnOfItsStart() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("one\ntwo\nthree".utf8))
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(NSRange(location: 5, length: 6))
        #expect(item.statusText.hasPrefix("Line 2, Column 2 · Selected 6 characters"))
    }
}
