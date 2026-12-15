import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

/// The pure rule behind the mode a new tab starts in (D69, docs/spec/editors.md#editor-item-and-mode-routing).
@Suite struct EditorDefaultModeRuleTests {
    static let byteLimit = TextModeLimits.fileByteCount
    static let lineLimit = TextModeLimits.lineByteCount
    static let smallFile: UInt64 = 100

    @Test func aTextTypeDefaultsToText() {
        #expect(EditorMode.defaultMode(isTextType: true) == .text)
    }

    @Test func aNonTextTypeDefaultsToHex() {
        #expect(EditorMode.defaultMode(isTextType: false) == .hex)
    }

    @Test func textIsLoadedOnlyUpToTheSizeLimit() {
        #expect(EditorMode.mayLoadText(byteCount: Self.byteLimit))
        #expect(!EditorMode.mayLoadText(byteCount: Self.byteLimit + 1))
    }
}

/// A new tab opens in its default mode once the text has loaded.
@MainActor
@Suite(.serialized) struct EditorDefaultModeTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorDefaultModeTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func makeItem(_ name: String, _ bytes: Data) throws -> EditorItem {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return try EditorItem(url: url)
    }

    func openedInDefaultMode(_ item: EditorItem) async -> EditorItem {
        item.openInDefaultMode()
        await item.finishTextLoad()
        return item
    }

    @Test(arguments: ["a.md", "a.MARKDOWN"])
    func aMarkdownFileOpensInTextWithMarkdownHighlighting(name: String) async throws {
        defer { cleanUp() }
        let source = "# Notes\n"
        let item = await openedInDefaultMode(try makeItem(name, Data(source.utf8)))
        #expect(item.mode == .text)
        #expect(item.isMarkdownHighlightingEnabled)
        #expect(item.markdownLayout == .source)
        #expect(item.controller.modeControl.segmentCount == 2)
        #expect(item.textView?.string == source)
    }

    @Test func markdownOverTheLimitOpensInTextWithoutMarkdownFeatures() async throws {
        defer { cleanUp() }
        let url = try makeItem("large.md", Data()).url
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: EditorMode.markdownByteLimit + 1)
        try handle.close()
        let item = await openedInDefaultMode(try EditorItem(url: url))
        #expect(item.mode == .text)
        #expect(item.largeText != nil)
        #expect(!item.isMarkdownHighlightingEnabled)
        #expect(!item.canUseMarkdownPreview)
    }

    @Test func committingMarkedTextPastThreeMiBDisablesMarkdownFeatures() async throws {
        defer { cleanUp() }
        let rowByteCount = 1024
        let row = String(repeating: "a", count: rowByteCount - 1) + "\n"
        let source = String(repeating: row, count: Int(EditorMode.markdownByteLimit) / rowByteCount)
        let item = await openedInDefaultMode(try makeItem("limit.md", Data(source.utf8)))
        #expect(item.isMarkdownHighlightingEnabled)
        #expect(item.controller.textController?.highlightsMarkdown == true)
        let view = try #require(item.textView)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.setMarkedText(
            "字", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.hasMarkedText())
        item.controller.textController?.endComposition()
        await item.finishTextLoad()
        #expect(item.length > EditorMode.markdownByteLimit)
        #expect(item.mode == .text)
        #expect(!item.isMarkdownHighlightingEnabled)
        #expect(!item.canUseMarkdownPreview)
        #expect(item.controller.textController?.highlightsMarkdown == false)
        item.undoInText()
        #expect(item.length <= EditorMode.markdownByteLimit)
        #expect(item.isMarkdownHighlightingEnabled)
        #expect(item.controller.textController?.highlightsMarkdown == true)
    }

    @Test func theLineTooLongReasonStaysOutOfTheStatusInHex() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("long.md", Data("# Hi\n".utf8)))
        item.setMode(.hex)
        item.viewerReason = .lineTooLong
        #expect(item.mode == .hex)
        #expect(item.markdownUnavailableReason == nil)
    }

    @Test func aTextFileOpensInText() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("a.txt", Data("hello\n".utf8)))
        #expect(item.mode == .text)
        #expect(item.preferredFirstResponder === item.textView)
        #expect(item.textView?.string == "hello\n")
    }

    @Test func aTextFileFocusesTheEditorAfterPreflight() async throws {
        defer { cleanUp() }
        let item = try makeItem("focus.txt", Data("hello\n".utf8))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        window.contentViewController = item.controller
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        item.openInDefaultMode()
        await item.finishTextLoad()
        #expect(window.firstResponder === item.textView)
        #expect(item.controller.encodingPopUp.isEnabled)
        #expect(item.controller.lineEndingPopUp.isEnabled)
    }

    @Test func aBinaryTypeOpensInHex() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("a.bin", Data("hello\n".utf8)))
        #expect(item.mode == .hex)
        #expect(item.controller.textController == nil)
    }

    @Test func aFileWithoutAKnownTypeOpensInHex() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("noextension", Data("hello\n".utf8)))
        #expect(item.mode == .hex)
    }

    @Test func anEmptyTextFileOpensInText() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("empty.txt", Data()))
        #expect(item.mode == .text)
    }

    @Test func aLineWithinTheLimitOpensInText() async throws {
        defer { cleanUp() }
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount)
        let item = await openedInDefaultMode(try makeItem("limit.txt", line + Data("\nb".utf8)))
        #expect(item.mode == .text)
    }

    @Test func aLineOverTheLimitOpensInViewer() async throws {
        defer { cleanUp() }
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1)
        let item = await openedInDefaultMode(try makeItem("long.txt", line))
        #expect(item.mode == .text)
        #expect(item.largeText != nil)
        #expect(item.controller.textController == nil)
    }

    @Test func aFileOverTheSizeLimitNeverStartsTheTextLoad() async throws {
        defer { cleanUp() }
        let item = try makeItem("big.txt", Data())
        let handle = try FileHandle(forWritingTo: item.url)
        try handle.truncate(atOffset: TextModeLimits.fileByteCount + 1)
        try handle.close()
        let reopened = try EditorItem(url: item.url)
        let opened = await openedInDefaultMode(reopened)
        #expect(opened.mode == .text)
        #expect(opened.textLoad == nil)
        #expect(opened.controller.textController == nil)
    }

    @Test func aSwitchBeforeTheLoadFinishesIsNotOverridden() async throws {
        defer { cleanUp() }
        let item = try makeItem("a.txt", Data("hello\n".utf8))
        item.openInDefaultMode()
        item.setMode(.text)
        item.setMode(.hex)
        await item.finishTextLoad()
        #expect(item.mode == .hex)
    }
}
