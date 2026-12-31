import AppKit
import Foundation
import Testing
import WorkspaceKit

@testable import EditorKit

/// Go to Line in Text, and ⌘L's title and enablement per mode (D77, docs/spec/editors.md#in-file-find-and-replace).
@MainActor
@Suite(.serialized) struct EditorGoToLineTests {
    final class RecordingHost: WorkspaceHost {
        var messages: [String] = []
        func showStatus(_ message: String) { messages.append(message) }
    }

    /// Lines: "ab" CRLF, "cd" CRLF, "😀" and e with a combining acute, a placeholder (the
    /// invalid byte), "z", and an empty last line.
    static let fileBytes =
        Data("ab\r\ncd\r\n😀e\u{0301}".utf8) + Data([0xFF]) + Data("z\r\n".utf8)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorGoToLineTests-\(UUID().uuidString).txt")

    func makeItem(bytes: Data = fileBytes) throws -> EditorItem {
        try bytes.write(to: url)
        return try EditorItem(url: url)
    }

    func showText(_ item: EditorItem) async -> NSTextView? {
        item.setMode(.text)
        await item.finishTextLoad()
        return item.textView
    }

    private func command() -> NSMenuItem {
        NSMenuItem(
            title: "Go to Offset…", action: #selector(HexEditorViewController.goToOffset(_:)),
            keyEquivalent: "")
    }

    @Test func bookmarksCycleAcrossRoundedTextPositions() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("éab".utf8))
        item.session.toggleByteBookmark(at: 1)
        item.session.toggleByteBookmark(at: 3)
        let text = try #require(await showText(item))
        text.setSelectedRange(NSRange(location: 0, length: 0))
        item.controller.nextByteBookmark(nil)
        #expect(text.selectedRange.location == 0)
        item.controller.nextByteBookmark(nil)
        #expect(text.selectedRange.location == 2)
        item.controller.nextByteBookmark(nil)
        #expect(text.selectedRange.location == 0)
        item.controller.previousByteBookmark(nil)
        #expect(text.selectedRange.location == 2)
    }

    @Test func bookmarksCyclePastEndInOverwriteMode() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.viewController.view
        item.isInsertMode = false
        item.session.toggleByteBookmark(at: 1)
        item.session.toggleByteBookmark(at: item.length)
        item.hexView.go(to: 1)
        item.controller.nextByteBookmark(nil)
        #expect(item.hexView.selection.cursor == item.length - 1)
        item.controller.nextByteBookmark(nil)
        #expect(item.hexView.selection.cursor == 1)
        item.controller.previousByteBookmark(nil)
        #expect(item.hexView.selection.cursor == item.length - 1)
    }

    @Test func bookmarksForgetRoundedTargetsAfterLeavingAndReturning() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data("éab".utf8))
        _ = item.viewController.view
        item.isInsertMode = false
        item.session.toggleByteBookmark(at: 1)
        item.session.toggleByteBookmark(at: item.length)
        item.hexView.go(to: 1)
        item.controller.nextByteBookmark(nil)
        item.isInsertMode = true
        item.hexView.go(to: 1)
        item.hexView.go(to: item.length - 1)
        item.controller.nextByteBookmark(nil)
        #expect(item.hexView.selection.cursor == item.length)

        let text = try #require(await showText(item))
        item.controller.nextByteBookmark(nil)
        #expect(text.selectedRange.location == 0)
        text.setSelectedRange(NSRange(location: 1, length: 0))
        text.setSelectedRange(NSRange(location: 0, length: 0))
        let menu = NSMenu()
        item.controller.listByteBookmarks(menu)
        #expect(menu.items.count == 2)
        #expect(menu.items.allSatisfy { $0.state == .off })
    }

    @Test func hexKeepsGoToOffsetEnabled() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let menuItem = command()
        #expect(item.controller.validateMenuItem(menuItem))
        #expect(menuItem.title == "Go to Offset…")
    }

    @Test func textTitlesTheCommandGoToLineOnceLoaded() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = await showText(item)
        let menuItem = command()
        #expect(item.controller.validateMenuItem(menuItem))
        #expect(menuItem.title == "Go to Line…")
    }

    @Test func goToLineIsDisabledBeforeTheTextHasLoaded() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.setMode(.text)
        let menuItem = command()
        #expect(!item.controller.validateMenuItem(menuItem))
        #expect(menuItem.title == "Go to Line…")
    }

    @Test func returningToHexRestoresTheTitle() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = await showText(item)
        item.setMode(.hex)
        let menuItem = command()
        menuItem.title = "Go to Line…"
        #expect(item.controller.validateMenuItem(menuItem))
        #expect(menuItem.title == "Go to Offset…")
    }

    @Test func lineAndColumnPutTheCaretAfterTheCharactersBeforeIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        item.goToLine(typing: "3:3")
        // "ab\r\n" and "cd\r\n" are 8 units; the emoji takes 2 and e with its mark 2.
        #expect(textView.selectedRange == NSRange(location: 8 + 2 + 2, length: 0))
        item.goToLine(typing: "3:4")
        #expect(textView.selectedRange == NSRange(location: 8 + 2 + 2 + 1, length: 0))
    }

    @Test func aLineAloneGoesToItsStart() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        item.goToLine(typing: " 2 ")
        #expect(textView.selectedRange == NSRange(location: 4, length: 0))
    }

    @Test func aLinePastTheEndGoesToTheLastLine() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        item.goToLine(typing: "500")
        #expect(textView.selectedRange == NSRange(location: textView.string.utf16.count, length: 0))
    }

    @Test func aColumnPastTheLineEndStopsBeforeItsCRLF() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        item.goToLine(typing: "1:50")
        #expect(textView.selectedRange == NSRange(location: 2, length: 0))
    }

    @Test func goingToALineReplacesTheSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        item.goToLine(typing: "2")
        #expect(textView.selectedRange.length == 0)
    }

    @Test func anEmptyFileGoesToItsOnlyLine() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: Data())
        let textView = try #require(await showText(item))
        item.goToLine(typing: "4:4")
        #expect(textView.selectedRange == NSRange(location: 0, length: 0))
    }

    @Test func theStatusLineShowsTheNewPlace() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = await showText(item)
        let host = RecordingHost()
        item.host = host
        item.goToLine(typing: "2:2")
        #expect(host.messages.last?.hasPrefix("Line 2, Column 2 · ") == true)
    }

    @Test func goingToALineFocusesTheTextView() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.contentView = item.controller.view
        window.makeFirstResponder(item.hexView)
        item.goToLine(typing: "2")
        #expect(window.firstResponder === textView)
    }

    @Test func aBadLineIsReportedAndLeavesTheCaret() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        let host = RecordingHost()
        item.host = host
        textView.setSelectedRange(NSRange(location: 3, length: 0))
        host.messages.removeAll()
        item.goToLine(typing: "0")
        item.goToLine(typing: "x")
        #expect(
            host.messages == [
                "“0”: Lines and columns count from 1",
                "“x”: Type a line (42) or a line and column (42:7)",
            ])
        #expect(textView.selectedRange == NSRange(location: 3, length: 0))
    }

    @Test func theTextViewStaysOnTextKit2() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let textView = try #require(await showText(item))
        item.goToLine(typing: "3:2")
        #expect(textView.textLayoutManager != nil)
    }
}
