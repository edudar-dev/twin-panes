import AppKit
import Testing
import WorkspaceKit

@testable import TextEditKit

/// The large-text viewer copies to its window's pasteboard (D47).
@MainActor
struct VirtualTextWindowPasteboardTests {
    private static let size = NSSize(width: 400, height: 200)

    @Test func copiesToTheWindowsPasteboard() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let window = MainWindow(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.editingPasteboard = pasteboard
        let shapingQueue = DispatchQueue(label: "virtual text window pasteboard test")
        let content = InMemoryVirtualText(rowCount: 100)
        let view = VirtualTextView(shapingQueue: shapingQueue)
        window.contentView?.addSubview(view)
        view.content = content
        view.setFrameSize(Self.size)
        await settle(content, shaping: shapingQueue)
        view.select(10..<16)

        view.copy(nil)
        view.removeFromSuperview()
        content.answerAll()

        #expect(pasteboard.string(forType: .string) == InMemoryVirtualText.copied(10..<16))
    }
}
