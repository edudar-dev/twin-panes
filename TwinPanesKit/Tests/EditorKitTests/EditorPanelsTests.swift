import AppKit
import Foundation
import Testing

@testable import EditorKit
@testable import TwinPanesCore

/// The find bar and the inspector are built only when something needs them, so opening a
/// tab doesn't pay for them (PLAN.md §9).
@MainActor
@Suite(.serialized) struct EditorPanelsTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorPanelsTests-\(UUID().uuidString).txt")

    func makeItem() throws -> EditorItem {
        try Data("one two one\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        _ = item.controller.view
        return item
    }

    func hasNoPanels(_ item: EditorItem) -> Bool {
        item.controller.builtFindBar == nil && item.controller.builtInspector == nil
    }

    @Test func aNewTabBuildsNeitherPanel() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(hasNoPanels(try makeItem()))
    }

    @Test func switchingModesBuildsNeitherPanel() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.setMode(.text)
        await item.finishTextLoad()
        item.setMode(.hex)
        #expect(hasNoPanels(item))
    }

    @Test func editingAndClosingATabBuildsNeitherPanel() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.controller.syncHexWithSession()
        item.willClose()
        #expect(hasNoPanels(item))
    }

    @Test func closingAFindBarThatWasNeverShownBuildsNothing() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.controller.editorCloseFind(nil)
        #expect(hasNoPanels(item))
    }

    @Test func validatingThePanelCommandsBuildsNothing() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let close = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.editorCloseFind(_:)),
            keyEquivalent: "")
        let inspector = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.toggleInspector(_:)),
            keyEquivalent: "")
        #expect(!item.controller.validateMenuItem(close))
        #expect(item.controller.validateMenuItem(inspector))
        #expect(inspector.title == "Show Inspector")
        #expect(hasNoPanels(item))
    }

    @Test func findShowsTheFindBarInTheTabAndBuildsNoInspector() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.controller.editorFind(nil)
        let bar = try #require(item.controller.builtFindBar)
        #expect(!bar.isHidden)
        #expect(bar.superview === item.controller.view)
        #expect(item.controller.builtInspector == nil)
    }

    @Test func theInspectorCommandShowsTheInspectorAndBuildsNoFindBar() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.controller.toggleInspector(nil)
        let inspector = try #require(item.controller.builtInspector)
        #expect(!inspector.isHidden)
        #expect(inspector.superview === item.controller.view)
        #expect(item.controller.builtFindBar == nil)
    }

    @Test func aFindBarFirstShownInTextModeSearchesText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.setMode(.text)
        await item.finishTextLoad()
        item.controller.editorFind(nil)
        #expect(item.controller.builtFindBar?.isTextMode == true)
    }

    @Test func anOpenInspectorComesBackAfterText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.controller.toggleInspector(nil)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.controller.builtInspector?.isHidden == true)
        item.setMode(.hex)
        #expect(item.controller.builtInspector?.isHidden == false)
    }
}
