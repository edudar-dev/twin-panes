import AppKit
import Testing
import WorkspaceKit

@testable import HexViewKit

/// Hex cuts, copies and pastes through its window's pasteboard (D47). Part of the clipboard
/// suite, which is serialized: only one clipboard edit runs at a time across all views.
extension HexClipboardTests {
    private func viewInWindow() -> (HexView, MainWindow) {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.editingPasteboard = clipboard.pasteboard
        let view = HexView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        window.contentView?.addSubview(view)
        view.dataSource = source
        view.delegate = spy
        return (view, window)
    }

    @Test func usesTheWindowsPasteboard() {
        let (view, window) = viewInWindow()
        #expect(view.pasteboard === clipboard.pasteboard)

        view.removeFromSuperview()

        #expect(view.pasteboard === NSPasteboard.general)
        withExtendedLifetime(window) {}
    }

    @Test func aCutStillWritesThereAfterTheViewLeavesItsWindow() async {
        let (view, window) = viewInWindow()
        view.select(1..<3)

        let cut = view.cutSelection()
        view.removeFromSuperview()
        await cut?.value

        #expect(clipboard.pasteboard.string(forType: .string) != nil)
        withExtendedLifetime(window) {}
    }
}
