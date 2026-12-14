import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import EditorKit

/// The text view takes no typing while it is brought up to date or its text is rewritten
/// (D71, D72, docs/spec/editors.md#editable-text-mode). Nothing here suspends between starting that work and
/// the assertions, so the work is certainly still under way.
@MainActor
@Suite(.serialized) struct EditorTextEditabilityTests {
    static let original = Data("one\r\ntwo\r\n".utf8)
    static let prefix = Data("zero\r\n".utf8)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextEditabilityTests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    private func makeItem() async throws -> EditorItem {
        try Self.original.write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    /// Changes the session behind the text view's back, which then has to catch up.
    private func insertPrefix(into item: EditorItem) throws {
        try item.session.replace(
            0..<0, with: Self.prefix, selectionBefore: 0..<0,
            selectionAfter: 0..<0)
    }

    private func type(_ text: String, into item: EditorItem) {
        item.textView?.insertText(text, replacementRange: NSRange(location: 0, length: 0))
    }

    @Test func theViewIsNotEditableAsSoonAsASyncStarts() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        try insertPrefix(into: item)
        #expect(item.textView?.isEditable == false)
        await item.finishTextLoad()
        #expect(item.textView?.isEditable == true)
    }

    @Test(arguments: [EditorSession.Change.saving, .saved, .fileChanged])
    func typingDuringASyncIsRefusedAfterANotification(change: EditorSession.Change) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        try insertPrefix(into: item)
        item.sessionChanged(change)
        type("x", into: item)
        #expect(try item.read(0..<item.length) == Self.prefix + Self.original)
        await item.finishTextLoad()
        #expect(item.textView?.isEditable == true)
    }

    @Test(arguments: [EditorSession.Change.saving, .saved, .fileChanged])
    func theViewStaysNotEditableDuringARewriteAfterANotification(
        change: EditorSession.Change
    ) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.convertLineEndings(to: .lf)
        item.sessionChanged(change)
        #expect(item.textView?.isEditable == false)
        await item.finishTextLoad()
        #expect(item.textView?.isEditable == true)
    }

    @Test func aSyncEndingDuringARewriteLeavesTheViewNotEditable() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        // Stands for a rewrite that outlasts the sync; a real one can't be held back.
        item.textRewrite = Task { for await _ in held {} }
        try insertPrefix(into: item)
        await item.textSync?.value
        #expect(item.textView?.isEditable == false)
        release.finish()
        await item.textRewrite?.value
    }
}
