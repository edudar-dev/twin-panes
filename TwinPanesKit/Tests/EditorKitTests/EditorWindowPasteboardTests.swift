import AppKit
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit

/// The editable Text view and the large-text viewer use their window's pasteboard (D47).
@MainActor
@Suite(.serialized) struct EditorWindowPasteboardTests {
    private static let original = "abcdef"

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("window-pasteboard-\(UUID().uuidString).txt")
    let pasteboard = NSPasteboard.withUniqueName()
    let window = MainWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    init() {
        window.isReleasedWhenClosed = false
        window.editingPasteboard = pasteboard
    }

    private func cleanUp() {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: url)
    }

    private func showText() async throws -> (EditorItem, NSTextView) {
        try Data(Self.original.utf8).write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        return (item, try #require(item.textView))
    }

    @Test func copyCutAndPasteUseTheWindowsPasteboard() async throws {
        defer { cleanUp() }
        let (item, textView) = try await showText()
        // The view's edits go nowhere once its tab is gone.
        defer { withExtendedLifetime(item) {} }
        textView.setSelectedRange(NSRange(location: 0, length: 2))
        textView.copy(nil)
        #expect(pasteboard.string(forType: .string) == "ab")

        textView.setSelectedRange(NSRange(location: 2, length: 2))
        textView.cut(nil)
        #expect(pasteboard.string(forType: .string) == "cd")
        #expect(textView.string == "abef")

        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.paste(nil)
        #expect(textView.string == "cdabef")
    }

    @Test func undoTakesBackAPasteAndACut() async throws {
        defer { cleanUp() }
        let (item, textView) = try await showText()
        // The view's edits go nowhere once its tab is gone.
        defer { withExtendedLifetime(item) {} }
        pasteboard.clearContents()
        pasteboard.setString("PQ", forType: .string)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.paste(nil)
        #expect(textView.string == "PQ" + Self.original)
        NSApp.sendAction(Selector(("undo:")), to: textView, from: nil)
        await item.finishTextLoad()
        #expect(textView.string == Self.original)

        textView.setSelectedRange(NSRange(location: 0, length: 2))
        textView.cut(nil)
        #expect(textView.string == "cdef")
        NSApp.sendAction(Selector(("undo:")), to: textView, from: nil)
        await item.finishTextLoad()
        #expect(textView.string == Self.original)
    }

    @Test func pasteIsEnabledByWhatTheWindowsPasteboardHolds() async throws {
        defer { cleanUp() }
        let (_, textView) = try await showText()
        let paste = NSMenuItem(
            title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        pasteboard.clearContents()
        #expect(!textView.validateUserInterfaceItem(paste))
        pasteboard.setString("PQ", forType: .string)
        #expect(textView.validateUserInterfaceItem(paste))
    }
}
