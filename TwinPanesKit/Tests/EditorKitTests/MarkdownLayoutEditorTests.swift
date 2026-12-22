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

    @Test func layoutControlShowsSymbolsAndNames() async throws {
        defer { cleanUp() }
        let md = try await open("note.md")
        let control = md.controller.markdownLayoutControl
        let segments = [
            ("text.alignleft", "Source"), ("rectangle.split.2x1", "Split"),
            ("doc.richtext", "Preview"),
        ]
        #expect(control.segmentCount == segments.count)
        for (index, segment) in segments.enumerated() {
            let image = try #require(control.image(forSegment: index))
            let expected = try #require(
                NSImage(
                    systemSymbolName: segment.0, accessibilityDescription: segment.1))
            let expectedPixels = try #require(expected.tiffRepresentation)
            #expect(image.tiffRepresentation == expectedPixels)
            #expect(image.accessibilityDescription == segment.1)
            #expect(control.label(forSegment: index)?.isEmpty != false)
            #expect(control.toolTip(forSegment: index) == segment.1)
        }
        #expect(control.toolTip == nil)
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
        for index in 0..<ctrl.markdownLayoutControl.segmentCount {
            #expect(
                ctrl.markdownLayoutControl.toolTip(forSegment: index)
                    == ctrl.markdownLayoutControl.toolTip)
        }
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

    @Test func previewFindRoutesToWebViewAndHidesUnsupportedOptions() async throws {
        defer { cleanUp() }
        let md = try await open("find.md", content: "# Heading\n\nAlpha needle beta.\n")
        let ctrl = md.controller
        ctrl.loadViewIfNeeded()

        md.setMarkdownLayout(.split)
        await md.finishMarkdownPreviewUpdates()
        ctrl.editorShowReplace(nil)
        #expect(!ctrl.findBar.isHidden)
        #expect(ctrl.findBar.showsReplace)
        #expect(!ctrl.findBar.wholeWord.isHidden)
        #expect(!ctrl.findBar.regularExpression.isHidden)
        #expect(!ctrl.findBar.findAll.isHidden)

        // Switching to Preview hides Replace row, Whole Word, Regex, and Find All.
        md.setMarkdownLayout(.preview)
        await md.finishMarkdownPreviewUpdates()
        #expect(!ctrl.findBar.showsReplace)
        #expect(ctrl.findBar.wholeWord.isHidden)
        #expect(ctrl.findBar.regularExpression.isHidden)
        #expect(ctrl.findBar.findAll.isHidden)

        let refused: [Selector] = [
            #selector(HexEditorViewController.editorFindAll(_:)),
            #selector(HexEditorViewController.editorUseSelectionForFind(_:)),
        ]
        for action in refused {
            let menu = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!ctrl.validateMenuItem(menu))
        }

        let preview = try #require(ctrl.markdownController?.previewView)
        await preview.waitForPageLoad()

        ctrl.findBar.field.stringValue = "needle"
        ctrl.find(.forward)
        let foundTask = try #require(ctrl.searchTask)
        await foundTask.value
        #expect(ctrl.findBar.statusLabel.stringValue == "Found")

        ctrl.findBar.field.stringValue = "absent-word-xyz"
        ctrl.patternChanged()
        ctrl.find(.forward)
        let missingTask = try #require(ctrl.searchTask)
        await missingTask.value
        #expect(ctrl.findBar.statusLabel.stringValue == "Not found")

        // Returning to Split restores Whole Word, Regex, and Find All.
        md.setMarkdownLayout(.split)
        #expect(!ctrl.findBar.wholeWord.isHidden)
        #expect(!ctrl.findBar.regularExpression.isHidden)
        #expect(!ctrl.findBar.findAll.isHidden)
    }

    @Test func switchingLayoutKeepsFocusInTheFindField() async throws {
        defer { cleanUp() }
        let md = try await open("focus.md", content: "# Title\n\nneedle\n")
        let ctrl = md.controller
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.contentView = ctrl.view
        ctrl.editorFind(nil)
        window.makeFirstResponder(ctrl.findBar.field)
        let fieldEditor = try #require(window.firstResponder)
        #expect((fieldEditor as? NSView)?.isDescendant(of: ctrl.findBar) == true)

        md.setMarkdownLayout(.split)
        await md.finishMarkdownPreviewUpdates()
        #expect(window.firstResponder === fieldEditor)
    }

    @Test func folderAccessScopeIsFetchedWhenAPreviewIsShownNotAtInstall() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("scope.md")
        try Data("# Title\n".utf8).write(to: url)
        let md = try EditorItem(url: url)
        var fetches = 0
        md.markdownFolderGrantScope = { _ in
            fetches += 1
            return nil
        }
        md.openInDefaultMode()
        await md.finishTextLoad()
        _ = md.controller.view
        #expect(fetches == 0)

        md.setMarkdownLayout(.split)
        #expect(fetches == 1)
        md.setMarkdownLayout(.source)
        md.controller.markdownController?.togglePreview()
        #expect(fetches == 2)
    }

    @Test func grantingAFolderReloadsOnlyMarkdownEditorsUnderIt() async throws {
        defer { cleanUp() }
        let inside = try await open("inside.md")
        let other = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownLayoutEditorTests-other-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let outsideURL = other.appendingPathComponent("outside.md")
        try Data("# Outside\n".utf8).write(to: outsideURL)
        let outside = try EditorItem(url: outsideURL)
        outside.openInDefaultMode()
        await outside.finishTextLoad()
        let plain = try await open("plain.txt")
        for item in [inside, outside] {
            item.setMarkdownLayout(.split)
            await item.finishMarkdownPreviewUpdates()
        }
        let insidePreview = try #require(inside.controller.markdownController?.previewView)
        let outsidePreview = try #require(outside.controller.markdownController?.previewView)
        let insideLoads = insidePreview.fullLoadCount
        let outsideLoads = outsidePreview.fullLoadCount

        for item in [inside, outside, plain] { item.reloadMarkdownIfGrantCovers(folder) }
        await inside.finishMarkdownPreviewUpdates()
        await outside.finishMarkdownPreviewUpdates()

        #expect(insidePreview.fullLoadCount == insideLoads + 1)
        #expect(outsidePreview.fullLoadCount == outsideLoads)
        #expect(plain.controller.markdownController == nil)
    }

    @Test func typingInSourcePatchesPreviewDomAfterTextDidChange() async throws {
        defer { cleanUp() }
        let md = try await open("live.md", content: "# Heading\n\nInitial paragraph.\n")
        md.setMarkdownLayout(.split)
        await md.finishMarkdownPreviewUpdates()
        let preview = try #require(md.controller.markdownController?.previewView)
        await preview.waitForPageLoad()
        let loadsBefore = preview.fullLoadCount
        let patchesBefore = preview.domPatchCount
        let textView = try #require(md.textView)
        let end = (textView.string as NSString).length - 1
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.insertText(" Patched.", replacementRange: NSRange(location: end, length: 0))
        await md.finishMarkdownPreviewUpdates()
        let updatedText =
            await preview.evaluatePreviewScript(
                "return document.getElementById('tp-md-content')?.textContent ?? ''") as? String
            ?? ""
        #expect(preview.fullLoadCount == loadsBefore)
        #expect(preview.domPatchCount > patchesBefore)
        #expect(updatedText.contains("Patched."))
    }
}
