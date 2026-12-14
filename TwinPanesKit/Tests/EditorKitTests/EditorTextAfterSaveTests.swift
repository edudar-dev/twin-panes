import AppKit
import Foundation
import Testing
import TextEditKit

@testable import EditorKit
@testable import TwinPanesCore

/// The text view after session changes that aren't edits: saves and outside changes of
/// the file (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite struct EditorTextAfterSaveTests {
    private static let original = "a\nb\n"
    private static let rewritten = "c\nd\n"
    private static let typed = "x"

    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextAfterSaveTests-\(UUID().uuidString)")
    private var url: URL { folder.appendingPathComponent("saved.txt") }

    /// A tab in Text over the file, with one unsaved character typed at its start.
    /// With `cloning`, the session keeps a clone of the file; without, it reads the file.
    private func makeEditedItem(cloning: Bool = true) async throws -> EditorItem {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(Self.original.utf8).write(to: url)
        let root = cloning ? folder.appendingPathComponent("Sessions") : nil
        let item = EditorItem(session: try EditorSession(url: url, sessionsRoot: root))
        _ = item.controller.view
        item.setMode(.text)
        await item.finishTextLoad()
        let textView = try #require(item.textView)
        textView.insertText(Self.typed, replacementRange: NSRange(location: 0, length: 0))
        return item
    }

    private func save(_ item: EditorItem) async throws {
        try await item.save()
        await item.finishSaving()
    }

    /// Writes other bytes of the same length into the file, as another app would, and has
    /// the session look at it.
    private func rewriteOutside(_ item: EditorItem) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data((Self.typed + Self.rewritten).utf8))
        try handle.close()
        item.session.startWatching()
        defer { item.session.stopWatching() }
        item.session.fileMayHaveChanged()
    }

    private func delete(under item: EditorItem) throws {
        try FileManager.default.removeItem(at: url)
        item.session.startWatching()
        defer { item.session.stopWatching() }
        item.session.fileMayHaveChanged()
    }

    @Test func lineEndingsStayConvertibleAfterASave() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        try await save(item)
        #expect(item.canConvertLineEndings(to: .crlf))
    }

    @Test func replaceStaysAvailableAfterASave() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        try await save(item)
        #expect(item.canReplaceInText)
    }

    @Test func anotherEncodingStaysPickableAfterASave() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        try await save(item)
        #expect(item.canReadTextAsAnotherEncoding)
    }

    @Test func theTextSelectionCarriesToHexRightAfterASave() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        item.textView?.setSelectedRange(NSRange(location: 1, length: 2))
        try await save(item)
        item.setMode(.hex)
        #expect(item.hexView.selection.range == 1..<3)
    }

    @Test func aSaveAfterAHexEditDoesNotPassTheOldTextOffAsCurrent() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        item.setMode(.hex)
        try item.session.replace(
            0..<1, with: Data("y".utf8), selectionBefore: 0..<0,
            selectionAfter: 0..<0)
        try await save(item)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textView?.string == "y" + Self.original)
    }

    @Test func theTextStaysCurrentWhenAnotherAppRewritesAClonedFile() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        try rewriteOutside(item)
        #expect(item.session.fileState == .changed)
        #expect(item.canReplaceInText)
        #expect(item.textView?.string == Self.typed + Self.original)
    }

    @Test func theTextStaysCurrentWhenTheFileIsDeleted() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem()
        try delete(under: item)
        #expect(item.session.fileState == .deleted)
        #expect(item.canReplaceInText)
    }

    @Test func theTextShowsBytesAnotherAppWroteIntoAFileReadLive() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await makeEditedItem(cloning: false)
        try rewriteOutside(item)
        await item.finishTextLoad()
        // The typed character is in the add buffer; the rest is read from the file.
        let bytes = try item.snapshot.readSequential(0..<item.length)
        #expect(item.textView?.string == String(decoding: bytes, as: UTF8.self))
        #expect(item.textView?.string != Self.typed + Self.original)
        #expect(item.canReplaceInText)
    }
}
