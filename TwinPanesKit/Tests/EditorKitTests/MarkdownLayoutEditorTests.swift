import AppKit
import Foundation
import Testing
import TextEditKit
import WorkspaceKit

@testable import EditorKit

@MainActor
@Suite(.serialized) struct MarkdownLayoutEditorTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("MarkdownLayoutEditorTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func open(
        _ name: String, content: String = "# Title\n\nBody text.\n"
    ) async throws -> EditorItem {
        let url = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.openInDefaultMode()
        await item.finishTextLoad()
        return item
    }

    @Test func headerLayoutControlAndMarkdownScopeFollowFileTypeAndMode() async throws {
        defer { cleanUp() }
        let md = try await open("note.md")
        let ctrl = md.controller
        #expect(!ctrl.markdownLayoutControl.isHidden)
        #expect(ctrl.markdownLayoutControl.isEnabled)
        #expect(ctrl.markdownLayoutControl.selectedSegment == 0)
        #expect(ctrl.commandScopes.contains(.item(.editor, part: "markdown")))

        md.setMode(.hex)
        #expect(ctrl.markdownLayoutControl.isHidden)
        #expect(!ctrl.commandScopes.contains(.item(.editor, part: "markdown")))

        let txt = try await open("plain.txt")
        #expect(txt.controller.markdownLayoutControl.isHidden)
        #expect(!txt.controller.commandScopes.contains(.item(.editor, part: "markdown")))
    }

    @Test func overThreeMiBMarkdownDisablesLayoutControlWithTooltip() async throws {
        defer { cleanUp() }
        let line = String(repeating: "a", count: 1023) + "\n"
        let lines = Int(EditorMode.markdownByteLimit) / 1024 + 2
        let md = try await open("big.md", content: String(repeating: line, count: lines))
        let ctrl = md.controller
        #expect(md.largeText == nil)
        #expect(!ctrl.markdownLayoutControl.isHidden)
        #expect(!ctrl.markdownLayoutControl.isEnabled)
        #expect(ctrl.markdownLayoutControl.toolTip?.contains("3 MiB") == true)
        #expect(!ctrl.commandScopes.contains(.item(.editor, part: "markdown")))
    }

    @Test func previewOnlyHidesPopupsDisablesTextCommandsAndOmitsLineColumn() async throws {
        defer { cleanUp() }
        let md = try await open("doc.md")
        let ctrl = md.controller
        md.setMarkdownLayout(.preview)
        await md.finishMarkdownPreviewUpdates()
        #expect(ctrl.encodingPopUp.isHidden)
        #expect(ctrl.lineEndingPopUp.isHidden)
        #expect(!md.statusText.contains("Line "))
        #expect(!md.statusText.contains("Column "))
        #expect(md.statusText.contains("UTF-8"))

        let disabled: [Selector] = [
            #selector(HexEditorViewController.undo(_:)),
            #selector(HexEditorViewController.redo(_:)),
            #selector(HexEditorViewController.goToOffset(_:)),
            #selector(HexEditorViewController.toggleWrapLines(_:)),
            #selector(HexEditorViewController.convertToUTF8(_:)),
            #selector(HexEditorViewController.editorShowReplace(_:)),
        ]
        for action in disabled {
            let menu = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!ctrl.validateMenuItem(menu))
        }

        // Toggling off remembers Preview and returning to Hex tears down WebKit.
        md.toggleMarkdownPreview()
        #expect(md.markdownLayout == .source)
        #expect(ctrl.markdownController?.previewView?.isWebViewCreated == true)
        md.toggleMarkdownPreview()
        #expect(md.markdownLayout == .preview)
        md.setMode(.hex)
        #expect(ctrl.markdownController?.previewView == nil)
    }
}
