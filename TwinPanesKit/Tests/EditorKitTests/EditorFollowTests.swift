import AppKit
import Foundation
import Testing
import TextEditKit

@testable import EditorKit
@testable import TwinPanesCore

/// Follow in an editor tab (docs/spec/editors.md#following-a-file).
@MainActor
@Suite(.serialized) struct EditorFollowTests {
    private static let lineCount = 300
    private static let windowSize = NSSize(width: 600, height: 400)

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorFollowTests-\(UUID().uuidString)")
    let url: URL

    init() throws {
        url = folder.appendingPathComponent("app.log")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(Self.lines(0..<Self.lineCount).utf8).write(to: url)
    }

    static func lines(_ numbers: Range<Int>) -> String {
        numbers.map { "line \($0)\n" }.joined()
    }

    func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func makeItem() async throws -> (EditorItem, NSWindow) {
        let item = try EditorItem(url: url)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = item.viewController
        window.setContentSize(Self.windowSize)
        item.session.startWatching()
        item.setMode(.text)
        await item.finishTextLoad()
        window.contentView?.layoutSubtreeIfNeeded()
        return (item, window)
    }

    func close(_ item: EditorItem, _ window: NSWindow) {
        item.willClose()
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    private final class Waiter {
        var reached: CheckedContinuation<Void, Never>?
    }

    /// Returns once the session holds `length` bytes and the text view shows them.
    func shown(_ length: Int, in item: EditorItem) async {
        let waiter = Waiter()
        await withCheckedContinuation { continuation in
            waiter.reached = continuation
            let check: @MainActor () -> Void = {
                guard item.length == UInt64(length) else { return }
                waiter.reached?.resume()
                waiter.reached = nil
            }
            item.session.observe(waiter) { _ in check() }
            check()
        }
        await item.finishTextLoad()
    }

    @Test func onlyWhatAFollowedFileGainsIsMarked() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        let text = try #require(item.textView)
        let marks = {
            text.enclosingScrollView?.subviews.first {
                $0.accessibilityIdentifier() == "newRowMarks"
            }
        }
        item.setFollowing(true)
        // An append is only recognized once the first look has seen the file as it was.
        await item.session.followLook?.value
        await item.finishTextLoad()
        #expect(marks() == nil)

        let added = Self.lines(Self.lineCount..<Self.lineCount + 2)
        try append(added)
        await shown(Self.lines(0..<Self.lineCount + 2).utf8.count, in: item)
        #expect(marks() != nil)

        item.setFollowing(false)
        #expect(marks() == nil)
    }

    @Test func undoingADeletionMarksNothing() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setFollowing(true)
        await item.session.followLook?.value
        await item.finishTextLoad()
        let text = try #require(item.textEditor)
        let view = try #require(item.textView)
        let length = view.string.utf16.count

        view.insertText("", replacementRange: NSRange(location: 0, length: 21))
        await item.finishTextLoad()
        _ = item.undo()
        await item.finishTextLoad()

        #expect(view.string.utf16.count == length && !text.shownText.isEmpty)
        #expect(
            view.enclosingScrollView?.subviews.contains {
                $0.accessibilityIdentifier() == "newRowMarks"
            } == false)
    }

    @Test func appendedLinesAppearAtTheEnd() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        #expect(!item.isFollowing)
        item.setFollowing(true)
        #expect(item.statusText.contains("Following"))
        let text = try #require(item.textEditor)
        #expect(text.isScrolledToEnd)

        try append("appended\n")
        await shown(Self.lines(0..<Self.lineCount).utf8.count + 9, in: item)

        #expect(text.shownText.hasSuffix("line 299\nappended\n"))
        #expect(text.isScrolledToEnd)
    }

    @Test func aReplacedFileThatLeavesTheViewerIsShownFromItsEnd() async throws {
        let longLine = String(repeating: "a", count: TextModeLimits.lineByteCount + 1)
        try Data(longLine.utf8).write(to: url)
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        #expect(item.largeText != nil)
        item.setFollowing(true)
        await item.session.followLook?.value
        await item.finishTextLoad()

        let replacement = Self.lines(0..<Self.lineCount * 2)
        try Data(replacement.utf8).write(to: url, options: .atomic)
        await shown(replacement.utf8.count, in: item)

        let text = try #require(item.textEditor)
        #expect(item.largeText == nil)
        #expect(text.isScrolledToEnd)
    }

    @Test func aFileReplacedWhileAnEncodingIsDetectedIsShownFromItsEnd() async throws {
        let longLine = String(repeating: "a", count: TextModeLimits.lineByteCount + 1)
        try Data(longLine.utf8).write(to: url)
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        let viewer = try #require(item.largeText)
        item.setFollowing(true)
        await item.session.followLook?.value
        await item.finishTextLoad()
        viewer.place = LargeTextPlace(selectedBytes: 2..<5, topByte: 0)

        item.readText(as: .macRoman)
        // No suspension since the command, so the detection has not answered yet.
        let replacement = Self.lines(0..<Self.lineCount * 2)
        try Data(replacement.utf8).write(to: url, options: .atomic)
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()

        let text = try #require(item.textEditor)
        #expect(item.largeText == nil)
        #expect(text.isScrolledToEnd)
    }

    @Test func aViewScrolledAwayKeepsItsPlace() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setFollowing(true)
        let text = try #require(item.textEditor)
        text.scrollToLine(1)
        #expect(text.topVisibleLine == 1)
        #expect(!text.isScrolledToEnd)
        // The look that turning Follow on starts has what tells an append apart.
        await item.session.followLook?.value

        try append("appended\n")
        await shown(Self.lines(0..<Self.lineCount).utf8.count + 9, in: item)

        #expect(text.topVisibleLine == 1)
    }

    @Test func aResizedViewKeepsFollowing() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setFollowing(true)
        let text = try #require(item.textEditor)
        await item.session.followLook?.value

        window.setContentSize(NSSize(width: Self.windowSize.width, height: 200))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(text.isScrolledToEnd)
        try append("appended\n")
        await shown(Self.lines(0..<Self.lineCount).utf8.count + 9, in: item)

        #expect(text.isScrolledToEnd)
    }

    @Test func theFirstAppendAfterASaveKeepsAPausedPlace() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setFollowing(true)
        let text = try #require(item.textEditor)
        await item.session.followLook?.value
        text.scrollToLine(10)
        try item.session.replace(
            0..<1, with: Data("L".utf8), selectionBefore: 0..<1, selectionAfter: 1..<1)
        try await item.session.save()
        await item.finishTextLoad()
        await item.session.followLook?.value
        let top = text.topVisibleLine

        try append("appended\n")
        await shown(Self.lines(0..<Self.lineCount).utf8.count + 9, in: item)

        #expect(text.shownText.hasSuffix("appended\n"))
        #expect(abs(text.topVisibleLine - top) < 1)
    }

    @Test func wrappingKeepsFollowing() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setFollowing(true)
        let text = try #require(item.textEditor)
        text.select(units: 0..<0)
        text.scrollToEnd()

        let scroller = try #require(text.view as? NSScrollView)
        scroller.scrollerStyle = .legacy
        scroller.autohidesScrollers = false
        window.layoutIfNeeded()
        text.scrollToEnd()
        text.setWrapsLines(false)
        #expect(text.staysAtEnd && text.isScrolledToEnd)
        text.setWrapsLines(true)
        #expect(text.staysAtEnd && text.isScrolledToEnd)
    }

    @Test func followIsAnIconToggle() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        let button = item.controller.followButton
        #expect(button.image != nil && button.imagePosition == .imageOnly)
        #expect(button.bezelStyle == .push && button.accessibilityLabel() == "Follow")
        #expect(button.toolTip?.isEmpty == false)
    }

    @Test func followIsForTextOnly() async throws {
        let (item, window) = try await makeItem()
        defer { close(item, window) }
        item.setMode(.hex)
        item.setFollowing(true)
        #expect(!item.isFollowing && item.controller.followButton.isHidden)
    }
}
