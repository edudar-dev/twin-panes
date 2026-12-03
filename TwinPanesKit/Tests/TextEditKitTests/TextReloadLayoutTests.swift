import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private struct ShownBytes: ByteReading {
    let data: Data
    init(_ text: String) { data = Data(text.utf8) }
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

/// The state `EditorTextSessionFuzzTests` (utf8, seed 2) is in when its operation 20
/// reloads the file, after which TextKit 2 layout never returns on macOS 26.
@MainActor
@Suite(.serialized) struct TextReloadLayoutTests {
    private static let initialSize = NSSize(width: 600, height: 400)
    /// Leaves the clip view the 703 by 36 points it has in the fuzz run.
    private static let contentSize = NSSize(width: 703, height: 36)
    private static let scrollOrigin = NSPoint(x: -32, y: 473)
    private static let caret = NSRange(location: 115, length: 0)

    private static let oldText =
        "\u{4F60}\u{4F60}x\n x\u{4F60}\rcxaa\u{FC}a\r\n \r\n \r\n\na\n\rc\u{FC}x\u{4F60}"
        + "\u{4F60}\u{E9}\r\na\u{4F60}\u{4F60} \u{FC}\n\u{E9}\u{4F60}\nc \r\nxx\u{E9}\u{4F60}b"
        + "\nxx\u{1F600}a\n\u{E9}\rxy\n\n\r\u{1F600}\u{E9}\r\n \u{E9}\u{E9}\rxb\u{4F60} \r"
        + "\u{1F600}xa\u{1F600}cac\rbx\na\u{E9}\n\n\u{E9}\r\n\u{4F60}\r\nb \r\nxaac\n\nb\u{E9}b"
        + "\u{4F60}\u{1F600}\u{4F60}a\u{4F60}\u{FC}\u{1F600}\u{4F60}\u{1F600}\r\n\r x "
    private static let newText =
        "\r\n\r\n\r\n\r\r\naaa\nc\u{4F60}\u{1F600}\n\u{E9}\n\u{4F60}\u{4F60}\u{1F600}c\n\r"
        + "\u{4F60}b\u{E9}ca\n\r\u{E9}\r\n  b\u{E9}a\r\n\r\n\u{4F60}\nb\r\u{1F600}\u{4F60}  a "
        + "\u{1F600}ac\rb\r\r\u{E9}\u{4F60}\u{FC}\rx\n\r\n\u{FC}x\r\n\u{E9}\u{4F60}\n\u{E9}\r\n"
        + "ab\n\u{4F60}\u{1F600}ac\nxx\u{E9}xcc\u{E9}abbx\n\nx\r\nc\r\u{1F600}\u{4F60}\u{4F60}a"
        + "x\u{1F600}\n\u{4F60}\u{1F600}bc\u{E9}\u{1F600}\u{E9}c\u{4F60}\u{1F600}\r\n\u{1F600}"
        + "\u{4F60}\nc\u{4F60}c"

    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.initialSize), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func scrollNearTheEnd(_ textView: NSTextView, in window: NSWindow) throws {
        let scrollView = try #require(textView.enclosingScrollView)
        textView.setSelectedRange(Self.caret)
        scrollView.contentView.scroll(to: Self.scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        window.layoutIfNeeded()
    }

    private func report(_ step: String, _ textView: NSTextView) {
        let clip = textView.enclosingScrollView?.contentView.bounds ?? .zero
        let line = "reload layout: \(step): frame \(textView.frame) clip \(clip)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }

    @Test func reloadingTheTextModeViewNearItsEndFinishesLayout() async throws {
        let controller = TextModeViewController()
        let window = window()
        defer { window.close() }
        window.contentViewController = controller
        window.setContentSize(Self.contentSize)
        await controller.load(ShownBytes(Self.oldText))
        window.layoutIfNeeded()
        try scrollNearTheEnd(controller.textView, in: window)
        report("app view before reload", controller.textView)
        await controller.load(ShownBytes(Self.newText))
        report("app view after reload", controller.textView)
        window.layoutIfNeeded()
        report("app view laid out", controller.textView)
        #expect(controller.textView.string.utf16.count == Self.newText.utf16.count)
    }

    /// The same without the app's code, to tell AppKit's part from ours.
    @Test func replacingAPlainTextViewsTextNearItsEndFinishesLayout() throws {
        let scrollView = NSTextView.scrollableTextView()
        let textView = try #require(scrollView.documentView as? NSTextView)
        try #require(textView.textLayoutManager != nil)
        textView.font = .monospacedSystemFont(
            ofSize: TextModeViewController.fontSize, weight: .regular)
        let window = window()
        defer { window.close() }
        window.contentView = scrollView
        window.setContentSize(Self.contentSize)
        textView.string = Self.oldText
        window.layoutIfNeeded()
        try scrollNearTheEnd(textView, in: window)
        report("plain view before reload", textView)
        textView.string = Self.newText
        report("plain view after reload", textView)
        window.layoutIfNeeded()
        report("plain view laid out", textView)
        #expect(textView.string.utf16.count == Self.newText.utf16.count)
    }
}
