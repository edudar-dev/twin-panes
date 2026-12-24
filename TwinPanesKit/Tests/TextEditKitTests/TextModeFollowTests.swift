import AppKit
import Foundation
import Testing

@testable import TextEditKit
@testable import TwinPanesCore

/// The editable view keeping the end of a growing file in view (docs/spec/editors.md#following-a-file).
@Suite(.serialized) @MainActor struct TextModeFollowTests {
    private static let windowSize = NSSize(width: 600, height: 400)
    private static let lineCount = 400
    private static let layoutPasses = 3

    /// The text is read again before the jump, so that the heights TextKit holds are
    /// estimates and it lays the view out again after the user has scrolled away.
    @Test(arguments: [NSScroller.Style.overlay, .legacy])
    func aScrollAfterJumpingToTheEndStays(_ style: NSScroller.Style) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextModeFollowTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = TextModeViewController()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = text
        window.setContentSize(Self.windowSize)
        let scrollView = try #require(text.view as? NSScrollView)
        scrollView.scrollerStyle = style
        var lines = (0..<Self.lineCount).map { "line \($0)\n" }.joined()
        try Data(lines.utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        window.layoutIfNeeded()
        text.followsEnd = true
        text.scrollToEnd()
        lines += "appended\n"
        try Data(lines.utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        text.scrollToEnd()
        #expect(text.isScrolledToEnd)

        let clip = scrollView.contentView
        clip.scroll(to: .zero)
        for _ in 0..<Self.layoutPasses {
            text.textView.needsLayout = true
            window.layoutIfNeeded()
        }

        #expect(clip.bounds.origin.y == 0)
        #expect(!text.staysAtEnd)
    }

    @Test func enlargingAPausedViewUntilTheEndShowsResumesFollowing() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextModeFollowTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = TextModeViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = text
        window.setContentSize(NSSize(width: 600, height: 300))
        try Data((0..<30).map { "line \($0)\n" }.joined().utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        window.layoutIfNeeded()
        text.followsEnd = true
        text.scrollToEnd()
        try #require((text.view as? NSScrollView)?.contentView).scroll(to: .zero)
        #expect(!text.scrollToEndButton.isHidden)

        window.setContentSize(NSSize(width: 600, height: 800))
        window.layoutIfNeeded()

        #expect(text.scrollToEndButton.isHidden && text.staysAtEnd)
    }

    @Test func theButtonShowsOnlyWhileFollowingAwayFromTheEnd() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextModeFollowTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = TextModeViewController()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = text
        window.setContentSize(Self.windowSize)
        let clip = try #require((text.view as? NSScrollView)?.contentView)
        try Data((0..<Self.lineCount).map { "line \($0)\n" }.joined().utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        window.layoutIfNeeded()
        let button = text.scrollToEndButton
        clip.scroll(to: .zero)
        #expect(button.isHidden)

        text.followsEnd = true
        text.scrollToEnd()
        #expect(button.isHidden)
        clip.scroll(to: .zero)
        #expect(!button.isHidden)
        expectAtBottom(button, of: text.view)
        window.setContentSize(NSSize(width: 300, height: 250))
        window.layoutIfNeeded()
        expectAtBottom(button, of: text.view)

        let selection = text.textView.selectedRange()
        button.performClick(nil)
        #expect(button.isHidden && text.staysAtEnd && text.isScrolledToEnd)
        #expect(text.textView.selectedRange() == selection)
        #expect(button.refusesFirstResponder && button.toolTip?.isEmpty == false)

        clip.scroll(to: .zero)
        text.followsEnd = false
        #expect(button.isHidden)
    }
}
