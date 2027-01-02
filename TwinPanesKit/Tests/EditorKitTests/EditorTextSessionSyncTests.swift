import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit
@testable import TwinPanesCore

/// Changes the session makes under the text view reach it as a window, not a reload
/// (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorTextSessionSyncTests {
    static let lineCount = 300
    static let longText = (0..<lineCount).map { "line \($0) h\u{E9}llo\n" }.joined()
    static let bigLine = "abcdefghi\n"
    static let bigText = String(
        repeating: bigLine, count: 2 * Int(TextTreeDiff.cheapWindowByteCount) / bigLine.utf8.count)
    static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    static let loadingNotice = "Loading…"

    @MainActor final class StatusSpy: WorkspaceHost {
        var messages: [String] = []
        var onStatus: ((String) -> Void)?
        func showStatus(_ message: String) {
            messages.append(message)
            onStatus?(message)
        }
    }

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextSessionSyncTests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)
    let host = StatusSpy()

    func makeItem(_ text: String = longText) async throws -> EditorItem {
        try Data(text.utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.host = host
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        host.messages.removeAll()
        return item
    }

    @Test func returningToTextDuringDecodeShowsTheEditableSurface() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.host = host
        host.onStatus = { message in
            guard message == Self.loadingNotice else { return }
            item.setMode(.hex)
            item.setMode(.text)
        }
        item.setMode(.text)
        await item.finishTextLoad()
        host.onStatus = nil
        #expect(item.mode == .text)
        #expect(item.textView?.string == "hello\n")
        #expect(item.controller.textController?.view.isHidden == false)
    }

    @Test func handingOffDuringDecodeLoadsTheReplacementSurface() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        let peer = EditorItem(session: item.session)
        defer {
            peer.willClose()
            item.willClose()
        }
        item.host = host
        host.onStatus = { [weak host] message in
            guard message == Self.loadingNotice else { return }
            host?.onStatus = nil
            item.setMode(.hex)
            peer.setMode(.text)
            peer.setMode(.hex)
            item.setMode(.text)
        }
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(host.onStatus == nil)
        #expect(item.textView?.string == "hello\n")
        #expect(item.textView?.isEditable == true)
    }

    @Test func aPreflightReadFailureRemainsInTheStatus() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.host = host
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.close()
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(host.messages.last?.hasPrefix("Couldn't read:") == true)
        #expect(item.controller.textController == nil)
    }

    func textController(_ item: EditorItem) throws -> TextModeViewController {
        try #require(item.controller.textController)
    }

    func scrollOrigin(_ item: EditorItem) throws -> NSPoint {
        let scrollView = try #require(try textController(item).view as? NSScrollView)
        return scrollView.contentView.bounds.origin
    }

    func type(_ text: String, replacing range: NSRange, in item: EditorItem) throws {
        let textView = try #require(item.textView)
        textView.setSelectedRange(range)
        textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    func putCaretAtTheEnd(of item: EditorItem) throws -> NSRange {
        let textView = try #require(item.textView)
        let caret = NSRange(location: (textView.string as NSString).length - 3, length: 0)
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(caret)
        window.layoutIfNeeded()
        return caret
    }

    func fileText(_ item: EditorItem) throws -> String {
        String(decoding: try item.read(0..<item.length), as: UTF8.self)
    }

    /// The text, the line index and the map's length are what a fresh load of the
    /// session's current version gives.
    func expectMatchesFreshLoad(_ item: EditorItem) async throws {
        let fresh = TextModeViewController()
        await fresh.load(item.snapshot)
        guard case .loaded(let shown) = try textController(item).loadState,
            case .loaded(let reloaded) = fresh.loadState
        else {
            Issue.record("both texts load")
            return
        }
        #expect(item.textView?.string == fresh.textView.string)
        #expect(shown.lineStarts == reloaded.lineStarts)
        #expect(shown.byteMap.byteCount == reloaded.byteMap.byteCount)
        #expect(try fileText(item) == fresh.textView.string)
    }

    @Test func undoAppliesAWindowInsteadOfLoadingAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        try type("xyz", replacing: NSRange(location: 8, length: 0), in: item)
        item.undoInText()
        await item.finishTextLoad()
        #expect(try textController(item).latestLoad == loads)
        #expect(item.textView?.string == Self.longText)
        try await expectMatchesFreshLoad(item)
    }

    @Test func aRevertKeepsTheCaretAndScrollFarFromTheChange() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        try type("XY", replacing: NSRange(location: 0, length: 0), in: item)
        let caret = try putCaretAtTheEnd(of: item)
        let origin = try scrollOrigin(item)
        item.session.revert()
        await item.finishTextLoad()
        #expect(item.textView?.string == Self.longText)
        #expect(item.textView?.selectedRange == NSRange(location: caret.location - 2, length: 0))
        #expect(try scrollOrigin(item) == origin)
        #expect(try textController(item).latestLoad == loads)
        try await expectMatchesFreshLoad(item)
    }

    @Test func aChangeOverMostOfTheFileLoadsAgainWithANotice() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Self.bigText)
        let loads = try textController(item).latestLoad
        let tail = UInt64(Self.bigLine.utf8.count)
        try item.session.replace(
            0..<(item.length - tail), with: Data("new\n".utf8), selectionBefore: 0..<0,
            selectionAfter: 0..<0)
        await item.finishTextLoad()
        #expect(host.messages.contains(Self.loadingNotice))
        #expect(try textController(item).latestLoad == loads + 1)
        #expect(item.textView?.string == "new\n" + Self.bigLine)
    }

    @Test func aReloadThatLeavesTheFileOverTheLimitShowsTheViewer() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let loads = try textController(item).latestLoad
        let oversized = Data(count: Int(TextModeLimits.fileByteCount) + 1)
        try oversized.write(to: url)
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()
        #expect(item.mode == .text && item.largeText?.readOnlyReason == .fileTooLarge)
        #expect(window.firstResponder === item.largeText?.textSurface)
        #expect(try textController(item).latestLoad == loads)
    }
}
