import AppKit
import Testing

@testable import EditorKit
@testable import HexViewKit

/// The find bar and the inspector are built when first shown, without changing how wide
/// the editor must be (docs/spec/editors.md#in-file-find-and-replace).
@MainActor
@Suite struct EditorPanelsOnDemandTests {
    private let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorPanelsOnDemandTests-\(UUID().uuidString).txt")

    private func makeItem() throws -> EditorItem {
        try Data("alpha\nbeta\n".utf8).write(to: url)
        return try EditorItem(url: url)
    }

    private func minimumWidth(of view: NSView) -> CGFloat {
        view.layoutSubtreeIfNeeded()
        return view.fittingSize.width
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
    func showingTheFindBarKeepsTheMinimumWidth(mode: EditorMode) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        _ = controller.view
        await show(mode, in: item)
        let before = minimumWidth(of: controller.view)

        controller.editorShowReplace(nil)

        let bar = try #require(controller.builtFindBar)
        #expect(!bar.isHidden)
        #expect(minimumWidth(of: controller.view) == before)
        #expect(before >= bar.fittingSize.width)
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

    @Test func showingTheInspectorKeepsTheMinimumWidth() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        _ = controller.view
        await show(.hex, in: item)
        let before = minimumWidth(of: controller.view)

        controller.toggleInspector(nil)

        let inspector = try #require(controller.builtInspector)
        #expect(!inspector.isHidden)
        #expect(!inspector.rows.isEmpty)
        #expect(minimumWidth(of: controller.view) == before)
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

    @Test func theMinimumWidthFollowsTheMode() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        _ = controller.view
        await show(.hex, in: item)
        let hex = minimumWidth(of: controller.view)
        await show(.text, in: item)
        // Text mode's bar also offers Whole Word and Regular Expression.
        #expect(minimumWidth(of: controller.view) > hex)
    }

    @Test func tabMovesFromTheFindFieldToTheReplaceField() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = controller
        item.setMode(.hex)
        window.layoutIfNeeded()

        controller.editorShowReplace(nil)
        // What the Tab key does in a focused field.
        let fieldEditor = try #require(window.firstResponder as? NSTextView)
        fieldEditor.insertTab(nil)

        let bar = try #require(controller.builtFindBar)
        let editor = window.firstResponder as? NSText
        #expect(editor?.delegate === bar.replaceField)
    }
}
