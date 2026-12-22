import AppKit
import EditorKit
import TextEditKit
import WorkspaceKit

extension SmokeTest {
    /// Returns the tab's EditorState v4 captured in Split layout, for the restoration check
    /// that runs once the tab is done.
    func markdownPreviewChecks(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab
    ) async -> EditorState? {
        let item = tab.item
        let window = tab.window
        guard prepareMarkdownAssetFixtures(check, tab: tab) else { return nil }
        defer {
            app.folderGrants.forget(tab.sub)
            app.folderGrants.forget(tab.workDir)
        }
        // Lazy WebKit starts nil in Source layout.
        check(
            Self.firstSubview(ofType: MarkdownPreviewView.self, in: item.viewController.view)
                == nil,
            "Markdown opens lazily without creating WebKit in Source layout")
        guard
            let layoutControl = Self.view(in: item.viewController.view, id: "editorMarkdownLayout")
                as? NSSegmentedControl,
            layoutControl.segmentCount == 3
        else {
            check(false, "editor header shows Source | Split | Preview")
            return nil
        }

        window.layoutIfNeeded()
        let segmentNames = ["Source", "Split", "Preview"]
        check(
            segmentNames.enumerated().allSatisfy { index, name in
                layoutControl.image(forSegment: index) != nil
                    && layoutControl.label(forSegment: index)?.isEmpty != false
                    && layoutControl.toolTip(forSegment: index) == name
            },
            "Markdown layout segments show icons and name tooltips")
        check(
            layoutControl.bounds.width >= layoutControl.intrinsicContentSize.width
                && layoutControl.bounds.height >= layoutControl.intrinsicContentSize.height
                && layoutControl.visibleRect.contains(layoutControl.bounds),
            "Markdown layout icons fit in the editor header")

        check(dispatch(Self.togglePreviewChord, in: window), "⇧⌘P opens Split from Source")
        await item.finishMarkdownPreviewUpdates()
        window.layoutIfNeeded()
        guard
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: item.viewController.view),
            preview.isWebViewCreated
        else {
            check(false, "Split creates WKWebView preview")
            return nil
        }

        await preview.waitForPageLoad()
        let rendered = await waitUntil {
            await Self.previewText(preview).contains("Section Target")
        }
        check(rendered, "the preview renders the document")
        check(
            item.markdownLayout == .split && layoutControl.selectedSegment == 1,
            "first ⇧⌘P opens Split layout")
        check(
            preview.frame.width > 50 && tab.text.frame.width > 50,
            "Split lays out both source and preview side by side")
        check(
            preview.isGrantBannerVisible,
            "relative images without covering FolderGrants show the grant banner")

        let xssRan = await preview.evaluatePreviewScript("return Boolean(window.__tpXss)") as? Bool
        let rawText = await Self.previewText(preview)
        check(
            xssRan == false && !rawText.contains("raw-html-omitted"),
            "raw HTML and script tags are omitted cleanly from rendered DOM")

        await verifyPreviewReadOnlyAndFind(
            check, item: item, window: window, layoutControl: layoutControl, preview: preview)
        await verifyPatchPreservesScrollAndSync(check, tab: tab, preview: preview)
        await verifyMarkdownSplitFindReplace(check, tab: tab, preview: preview)
        await verifyImagesAndGrants(check, tab: tab, preview: preview)
        let restorableState = captureMarkdownRestorationState(check, tab: tab)
        await verifyPreviewShortcutScope(check, tab: tab)
        await verifyMarkdownBudgets(check, tab: tab)
        return restorableState
    }

    static let togglePreviewChord = KeyChord("p", [.command, .shift])

    static func previewText(_ preview: MarkdownPreviewView) async -> String {
        await preview.evaluatePreviewScript(
            "return document.getElementById('tp-md-content')?.textContent ?? ''") as? String ?? ""
    }

    private func verifyPreviewReadOnlyAndFind(
        _ check: (Bool, String) -> Void, item: EditorItem, window: NSWindow,
        layoutControl: NSSegmentedControl, preview: MarkdownPreviewView
    ) async {
        check(dispatch(Self.togglePreviewChord, in: window), "⇧⌘P toggles back to Source")
        check(item.markdownLayout == .source && preview.isWebViewCreated, "Source keeps WebKit")
        layoutControl.selectedSegment = 2
        layoutControl.sendAction(layoutControl.action, to: layoutControl.target)
        await item.finishMarkdownPreviewUpdates()
        check(item.markdownLayout == .preview, "header switches to Preview layout")
        check(
            !item.statusText.contains("Line ") && !item.statusText.contains("Column "),
            "Preview omits Line/Column from status: \(item.statusText)")
        let encodingPopUp = Self.view(in: item.viewController.view, id: "editorEncoding")
        let lineEndingPopUp = Self.view(in: item.viewController.view, id: "editorLineEndings")
        check(
            encodingPopUp?.isHidden == true && lineEndingPopUp?.isHidden == true,
            "Preview hides Encoding and Line Endings pop-ups")
        for sel in [
            #selector(HexEditorActions.undo(_:)),
            #selector(HexEditorActions.goToOffset(_:)),
            #selector(HexEditorActions.editorFindAll(_:)),
            #selector(HexEditorActions.editorShowReplace(_:)),
        ] {
            let validator =
                CommandDispatcher.target(for: sel, in: window) as? NSMenuItemValidation
            let mi = NSMenuItem(title: "", action: sel, keyEquivalent: "")
            check(validator?.validateMenuItem(mi) == false, "Preview disables \(sel)")
        }
        check(
            dispatch(Self.togglePreviewChord, in: window) && item.markdownLayout == .source,
            "⇧⌘P hides Preview back to Source")
        check(
            dispatch(Self.togglePreviewChord, in: window) && item.markdownLayout == .preview,
            "⇧⌘P remembers Preview layout")

        await item.finishMarkdownPreviewUpdates()
        check(dispatch(KeyChord("f", .command), in: window), "⌘F opens Find bar in Preview")
        let findField = Self.view(in: item.viewController.view, id: "findField") as? NSSearchField
        let findStatus = Self.view(in: item.viewController.view, id: "findStatus") as? NSTextField
        let wholeWord = Self.view(in: item.viewController.view, id: "findWholeWord")
        let regex = Self.view(in: item.viewController.view, id: "findRegularExpression")
        let findAll = Self.button("Find All", in: item.viewController.view)
        check(
            findField?.isHiddenOrHasHiddenAncestor == false && wholeWord?.isHidden == true
                && regex?.isHidden == true && findAll?.isHidden == true,
            "Preview Find hides Regex, Whole Word, and Find All")
        findField?.stringValue = "needle"
        if let findNext = app.registry.command(.editorFindNext) {
            _ = app.dispatcher.perform(findNext, in: window)
        } else {
            check(false, "the Find Next command exists")
        }
        _ = await waitUntil { !(findStatus?.stringValue ?? "").isEmpty }
        check(
            findStatus?.stringValue == "Found",
            "Preview Find finds rendered text (\(findStatus?.stringValue ?? ""))")
        check(dispatch(.escape, in: window), "Esc closes Preview Find bar")

        let viewMenu = NSApp.mainMenu?.item(withTitle: "View")?.submenu
        check(
            ["Source", "Split", "Preview"].allSatisfy {
                viewMenu?.item(withTitle: "Markdown Layout")?.submenu?.item(withTitle: $0) != nil
            },
            "View > Markdown Layout retains the three text titles")
        if let splitCmd = app.registry.command(.markdownLayoutSplit) {
            _ = app.dispatcher.perform(splitCmd, in: window)
        } else {
            check(false, "the Markdown Layout Split command exists")
        }
        await item.finishMarkdownPreviewUpdates()
        check(item.markdownLayout == .split, "View > Markdown Layout > Split switches to Split")
    }
}
