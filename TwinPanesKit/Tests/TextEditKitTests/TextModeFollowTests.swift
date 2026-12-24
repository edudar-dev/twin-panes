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

    @Test(arguments: [("one\ntwo", "\nthree"), ("one\r\ntwo", "\r\nthree")])
    func aLeadingLineBreakDoesNotMarkTheRowBeforeIt(old: String, added: String) async throws {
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
        text.newRows.isAttended = { _ in false }
        try Data(old.utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        text.followsEnd = true
        let previous = text.textLength
        try Data((old + added).utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        text.markAppended(from: previous)
        window.layoutIfNeeded()

        let tint = try #require(text.newRows.overlay.tintLayers.first?.frame)
        let line = TextLineMetrics.lineHeight(for: try #require(text.textView.font))
        #expect(tint.height < 1.5 * line)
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

    @Test(arguments: [5, 400])
    func theDotsSitUnderTheLastLineWhileFollowingAtTheEnd(_ lines: Int) async throws {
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
        try Data((0..<lines).map { "line \($0)\n" }.joined().utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        window.layoutIfNeeded()
        let dots = text.waitingDots
        #expect(dots.isHidden)

        text.followsEnd = true
        text.scrollToEnd()
        window.layoutIfNeeded()
        #expect(!dots.isHidden && dots.superview === text.view)
        #expect(text.view.bounds.contains(dots.frame))
        let layout = try #require(text.textView.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        let textBottom =
            text.textView.textContainerOrigin.y
            + layout.usageBoundsForTextContainer.maxY
        let bottomInView = text.textView.convert(NSPoint(x: 0, y: textBottom), to: text.view).y
        #expect(dots.frame.minY >= bottomInView - 1)
        let firstDot = try #require(dots.layer?.sublayers?.first)
        let gutter = try #require(text.lineNumberRuler).frame.maxX
        #expect(dots.frame.minX + firstDot.frame.minX >= gutter)

        if lines == Self.lineCount {
            let clip = try #require((text.view as? NSScrollView)?.contentView)
            clip.scroll(to: .zero)
            #expect(dots.isHidden)
            text.scrollToEnd()
            #expect(!dots.isHidden)
        }
        text.followsEnd = false
        #expect(dots.isHidden)
    }

    @Test func appendedLinesAreTintedUntilFollowIsOff() async throws {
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
        text.newRows.isAttended = { _ in false }
        try Data("one\ntwo\n".utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        text.followsEnd = true
        let previous = text.textLength
        try Data("one\ntwo\nthree\nfour\n".utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        text.markAppended(from: previous)
        window.layoutIfNeeded()

        let tint = try #require(text.newRows.overlay.tintLayers.first?.frame)
        let line = TextLineMetrics.lineHeight(for: try #require(text.textView.font))
        #expect(abs(tint.height - 2 * line) <= 2 && tint.minY > line)
        #expect(tint.minX >= (text.lineNumberRuler?.frame.maxX ?? 0))
        #expect(text.newRows.overlay.separatorLayers.count == 1)

        text.followsEnd = false
        #expect(text.newRows.overlay.tintLayers.isEmpty)
    }

    /// A followed text with no final newline, shown at its end.
    private func followed(
        _ content: String, _ check: (TextModeViewController, NSScrollView, NSWindow) throws -> Void
    ) async throws {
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
        try Data(content.utf8).write(to: url)
        await text.load(try ByteSource(url: url))
        window.layoutIfNeeded()
        text.followsEnd = true
        text.scrollToEnd()
        window.layoutIfNeeded()
        try check(text, try #require(text.view as? NSScrollView), window)
    }

    private func textBottom(of text: TextModeViewController) throws -> CGFloat {
        let layout = try #require(text.textView.textLayoutManager)
        layout.textViewportLayoutController.layoutViewport()
        let y = text.textView.textContainerOrigin.y + layout.usageBoundsForTextContainer.maxY
        return text.textView.convert(NSPoint(x: 0, y: y), to: text.view).y
    }

    @Test func aSmallScrollUpTakesTheDotsWithTheText() async throws {
        let lines = (0..<200).map { "line \($0)" }.joined(separator: "\n")
        try await followed(lines) { text, scrollView, _ in
            let clip = scrollView.contentView
            let smallScroll: CGFloat = 20
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY - smallScroll))
            #expect(!text.waitingDots.isHidden)
            let bottom = try textBottom(of: text)
            #expect(text.waitingDots.frame.minY >= bottom - 1)
        }
    }

    @Test func togglingWrappingMovesTheDotsWithTheText() async throws {
        let long = String(repeating: "word ", count: 40)
        try await followed(long + "\n" + long) { text, _, window in
            for wraps in [false, true, false] {
                text.setWrapsLines(wraps)
                window.layoutIfNeeded()
                let bottom = try textBottom(of: text)
                #expect(abs(text.waitingDots.frame.minY - bottom) <= 1, "wraps: \(wraps)")
            }
        }
    }

    @Test func scrollingSidewaysLeavesTheDotsInPlace() async throws {
        try await followed(String(repeating: "word ", count: 400)) { text, scrollView, window in
            text.setWrapsLines(false)
            window.layoutIfNeeded()
            let resting = text.waitingDots.frame.minX
            let clip = scrollView.contentView
            let sideways: CGFloat = 300
            clip.scroll(to: NSPoint(x: clip.bounds.minX + sideways, y: clip.bounds.minY))
            #expect(!text.waitingDots.isHidden && text.waitingDots.frame.minX == resting)
        }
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
