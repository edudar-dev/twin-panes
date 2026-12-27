import AppKit
import Testing

@testable import EditorKit
@testable import HexViewKit

/// The find bar and the inspector are built when first shown
/// (docs/spec/editors.md#in-file-find-and-replace).
@MainActor
@Suite struct EditorPanelsOnDemandTests {
    private let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorPanelsOnDemandTests-\(UUID().uuidString).txt")

    private func makeItem() throws -> EditorItem {
        try Data("alpha\nbeta\n".utf8).write(to: url)
        return try EditorItem(url: url)
    }

    private func show(_ mode: EditorMode, in item: EditorItem) async {
        item.setMode(mode)
        await item.finishTextLoad()
    }

    @Test(arguments: [EditorMode.hex, .text])
    func openingAndSwitchingModesBuildsNoFindBar(mode: EditorMode) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        await show(mode, in: item)
        #expect(item.controller.builtFindBar == nil)
    }

    @Test(arguments: [EditorMode.hex, .text])
    func openingAndSwitchingModesBuildsNoInspector(mode: EditorMode) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        await show(mode, in: item)
        await show(.hex, in: item)
        #expect(item.controller.builtInspector == nil)
    }

    @Test func theInspectorShowsTheBytesWhenOpened() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        _ = controller.view
        await show(.hex, in: item)

        controller.toggleInspector(nil)

        let inspector = try #require(controller.builtInspector)
        #expect(!inspector.isHidden)
        #expect(!inspector.rows.isEmpty)
    }

    @Test func theInspectorComesBackWithHex() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        _ = controller.view
        controller.toggleInspector(nil)
        await show(.text, in: item)
        #expect(controller.builtInspector?.isHidden == true)
        await show(.hex, in: item)
        #expect(controller.builtInspector?.isHidden == false)
    }

    /// The replace row shows or not, and the window has a key view loop from before the
    /// bar existed (a restored tab's) or not.
    @Test(arguments: [false, true], [false, true])
    func tabLeavesTheFindField(replacing: Bool, inAShownWindow: Bool) throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = controller
        // Nothing in the editor keeps a window it is the content of from shrinking around it.
        controller.view.widthAnchor.constraint(equalToConstant: 900).isActive = true
        item.setMode(.hex)
        window.layoutIfNeeded()
        // What AppKit does when it first shows a window.
        if inAShownWindow { window.recalculateKeyViewLoop() }

        if replacing {
            controller.editorShowReplace(nil)
        } else {
            controller.editorFind(nil)
        }
        let bar = try #require(controller.builtFindBar)
        // What the Tab key does in a focused field.
        func pressTab() throws {
            try #require(window.firstResponder as? NSTextView).insertTab(nil)
        }
        func focused() -> AnyObject? {
            (window.firstResponder as? NSTextView)?.delegate ?? window.firstResponder
        }

        try pressTab()

        if replacing {
            #expect(focused() === bar.replaceField)
            if inAShownWindow {
                try pressTab()
                #expect(focused() === controller.hexView)
            }
        } else if inAShownWindow {
            #expect(focused() === controller.hexView)
        }
    }
}
