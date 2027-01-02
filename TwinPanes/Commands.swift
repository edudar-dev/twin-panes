import AppKit
import BrowserKit
import EditorKit
import WorkspaceKit

/// Action selectors for app-level and placeholder commands. Declared once so
/// `#selector` has something to point at; the responders implement the methods
/// without conforming (they're found through the responder chain).
@objc protocol AppActions {
    @objc optional func showAbout(_ sender: Any?)
    @objc optional func showSettings(_ sender: Any?)
    @objc optional func newMainWindow(_ sender: Any?)
    @objc optional func mergeAllMainWindows(_ sender: Any?)
    @objc optional func openRecentFile(_ sender: Any?)
    @objc optional func clearRecentFiles(_ sender: Any?)
    @objc optional func locateRecentFile(_ sender: Any?)
    @objc optional func toggleFunctionKeys(_ sender: Any?)
    @objc optional func newBrowserTab(_ sender: Any?)
    @objc optional func newEditorTab(_ sender: Any?)
    @objc optional func newEditorView(_ sender: Any?)
    @objc optional func showTestSheet(_ sender: Any?)
    @objc optional func probeFile(_ sender: Any?)
    @objc optional func probeFolder(_ sender: Any?)
    @objc optional func resolveSavedBookmarks(_ sender: Any?)
    @objc optional func showSpikeReport(_ sender: Any?)
    @objc optional func exportSpikeReport(_ sender: Any?)
    @objc optional func goHome(_ sender: Any?)
    @objc optional func goDesktop(_ sender: Any?)
    @objc optional func goDocuments(_ sender: Any?)
    @objc optional func goDownloads(_ sender: Any?)
    @objc optional func goApplications(_ sender: Any?)
    @objc optional func goUtilities(_ sender: Any?)
}

extension CommandID {
    static let about: CommandID = "app.about"
    static let settings: CommandID = "app.settings"
    static let quit: CommandID = "app.quit"
    static let newWindow: CommandID = "app.newWindow"
    static let openFile: CommandID = "file.open"
    static let toggleByteBookmark: CommandID = "editor.toggleByteBookmark"
    static let nextByteBookmark: CommandID = "editor.nextByteBookmark"
    static let previousByteBookmark: CommandID = "editor.previousByteBookmark"
    static let goToOffset: CommandID = "editor.goToOffset"
    static let editorInsertMode: CommandID = "editor.insertMode"
    static let editorModeText: CommandID = "editor.mode.text"
    static let editorModeHex: CommandID = "editor.mode.hex"
    static let markdownTogglePreview: CommandID = "editor.markdown.togglePreview"
    static let markdownLayoutSource: CommandID = "editor.markdown.layout.source"
    static let markdownLayoutSplit: CommandID = "editor.markdown.layout.split"
    static let markdownLayoutPreview: CommandID = "editor.markdown.layout.preview"
    static let editorTextWrapLines: CommandID = "editor.text.wrapLines"
    static let editorTextConvertToUTF8: CommandID = "editor.text.convertToUTF8"
    static let cut: CommandID = "edit.cut"
    static let deleteSelection: CommandID = "edit.delete"
    static let copyAsHex: CommandID = "editor.copyAsHex"
    static let copyAsText: CommandID = "editor.copyAsText"
    static let insertFromFile: CommandID = "editor.insertFromFile"
    static let saveSelection: CommandID = "editor.saveSelection"
    static let save: CommandID = "file.save"
    static let revertToSaved: CommandID = "file.revertToSaved"
    static let saveAs: CommandID = "file.saveAs"
    static let newBrowserTab: CommandID = "workspace.newBrowserTab"
    static let newEditorTab: CommandID = "workspace.newEditorTab"
    static let newEditorView: CommandID = "editor.newView"
    static let closeTab: CommandID = "workspace.closeTab"
    static let closeWindow: CommandID = "window.close"
    static let toggleZoom: CommandID = "workspace.toggleZoom"
    static let exitZoom: CommandID = "workspace.exitZoom"
    static let nextTab: CommandID = "workspace.nextTab"
    static let previousTab: CommandID = "workspace.previousTab"
    static let toggleSidebar: CommandID = "view.toggleSidebar"
    static let togglePreviewPane: CommandID = "view.togglePreviewPane"
    static let toggleFunctionKeys: CommandID = "view.toggleFunctionKeys"
    static let moveDividerLeft: CommandID = "view.moveDividerLeft"
    static let moveDividerRight: CommandID = "view.moveDividerRight"
    static let equalizePanels: CommandID = "view.equalizePanels"
    static let toggleFollow: CommandID = "view.follow"
    static let viewZoomIn: CommandID = "view.zoomIn"
    static let viewZoomOut: CommandID = "view.zoomOut"
    static let viewActualSize: CommandID = "view.actualSize"
    static let switchPanel: CommandID = "panel.switch"
    static let moveTabToOtherPanel: CommandID = "panel.moveTab"
    static let moveTabToNewWindow: CommandID = "window.moveTabToNewWindow"
    static let mergeAllWindows: CommandID = "window.mergeAll"
    static let browserView: CommandID = "browser.view"
    static let browserViewInSamePanel: CommandID = "browser.viewInSamePanel"
    static let browserEdit: CommandID = "browser.edit"
    static let browserOpen: CommandID = "browser.open"
    static let browserOpenInEditor: CommandID = "browser.openInEditor"
    static let browserParent: CommandID = "browser.parent"
    static let browserSelectFirst: CommandID = "browser.selectFirst"
    static let browserSelectLast: CommandID = "browser.selectLast"
    static let browserGoToFolder: CommandID = "browser.goToFolder"
    static let browserToggleHidden: CommandID = "browser.toggleHidden"
    static let browserBack: CommandID = "browser.back"
    static let browserShowPackageContents: CommandID = "browser.showPackageContents"
    static let browserForward: CommandID = "browser.forward"
    static let goHome: CommandID = "go.home"
    static let goDesktop: CommandID = "go.desktop"
    static let goDocuments: CommandID = "go.documents"
    static let goDownloads: CommandID = "go.downloads"
    static let goApplications: CommandID = "go.applications"
    static let goUtilities: CommandID = "go.utilities"
    static let browserRename: CommandID = "browser.rename"
    static let browserCopyToOtherPanel: CommandID = "browser.copyToOtherPanel"
    static let browserMoveToOtherPanel: CommandID = "browser.moveToOtherPanel"
    static let browserNewFolder: CommandID = "browser.newFolder"
    static let browserNewFile: CommandID = "browser.newFile"
    static let browserTrash: CommandID = "browser.trash"
    static let browserDeletePermanently: CommandID = "browser.deletePermanently"
    static let editorFind: CommandID = "editor.find"
    static let editorFindNext: CommandID = "editor.findNext"
    static let editorFindPrevious: CommandID = "editor.findPrevious"
    static let editorFindAll: CommandID = "editor.findAll"
    static let editorUseSelectionForFind: CommandID = "editor.useSelectionForFind"
    static let editorCloseFind: CommandID = "editor.closeFind"
    static let editorShowReplace: CommandID = "editor.showReplace"
    static let editorReplace: CommandID = "editor.replace"
    static let editorReplaceAndFind: CommandID = "editor.replaceAndFind"
    static let editorReplaceAll: CommandID = "editor.replaceAll"
    static let toggleInspector: CommandID = "editor.toggleInspector"
    static let toggleChecksum: CommandID = "editor.toggleChecksum"
    static let showTestSheet: CommandID = "debug.showTestSheet"
    static let probeFile: CommandID = "debug.probeFile"
    static let probeFolder: CommandID = "debug.probeFolder"
    static let resolveBookmarks: CommandID = "debug.resolveBookmarks"
    static let showSpikeReport: CommandID = "debug.showSpikeReport"
    static let exportSpikeReport: CommandID = "debug.exportSpikeReport"
}

extension ItemKind {
    static let report: ItemKind = "report"
}

/// The command catalog and default bindings (D21). F3 is the context-dependent
/// example: View in a browser, Find Next in an editor.
@MainActor
enum DefaultCommands {
    static func makeRegistry() -> CommandRegistry {
        let registry = CommandRegistry()
        let browser = BindingScope.item(.browser)
        let fileList = BindingScope.item(.browser, part: "fileList")
        let pathField = BindingScope.item(.browser, part: "pathField")
        let editor = BindingScope.item(.editor)
        let markdownEditor = BindingScope.item(.editor, part: "markdown")
        let findBar = BindingScope.item(.editor, part: "findBar")
        let quickView = BindingScope.item(.quickView)

        func add(
            _ id: CommandID, _ title: String, _ action: Selector,
            scope: BindingScope = .app, configurable: Bool = true, accented: Bool = false
        ) {
            registry.register(
                Command(
                    id, title: title, action: action, defaultScope: scope,
                    isUserConfigurable: configurable, isAccented: accented))
        }
        add(.about, "About Twin Panes", #selector(AppActions.showAbout(_:)))
        add(.settings, "Settings…", #selector(AppActions.showSettings(_:)))
        add(.quit, "Quit Twin Panes", #selector(NSApplication.terminate(_:)))
        add(.newWindow, "New Window", #selector(AppActions.newMainWindow(_:)))
        add(.openFile, "Open…", #selector(NSDocumentController.openDocument(_:)))
        add(
            .toggleByteBookmark, "Toggle Bookmark",
            #selector(HexEditorActions.toggleByteBookmark(_:)), scope: editor)
        add(
            .nextByteBookmark, "Next Bookmark",
            #selector(HexEditorActions.nextByteBookmark(_:)), scope: editor)
        add(
            .previousByteBookmark, "Previous Bookmark",
            #selector(HexEditorActions.previousByteBookmark(_:)), scope: editor)
        add(.goToOffset, "Go to Offset…", #selector(HexEditorActions.goToOffset(_:)), scope: editor)
        add(
            .editorInsertMode, "Insert Mode", #selector(HexEditorActions.toggleInsertMode(_:)),
            scope: editor)
        add(.editorModeText, "Text", #selector(HexEditorActions.showTextMode(_:)), scope: editor)
        add(.editorModeHex, "Hex", #selector(HexEditorActions.showHexMode(_:)), scope: editor)
        add(
            .markdownTogglePreview, "Show Markdown Preview",
            #selector(HexEditorActions.toggleMarkdownPreview(_:)), scope: markdownEditor)
        add(
            .markdownLayoutSource, "Source",
            #selector(HexEditorActions.showMarkdownSource(_:)), scope: markdownEditor)
        add(
            .markdownLayoutSplit, "Split",
            #selector(HexEditorActions.showMarkdownSplit(_:)), scope: markdownEditor)
        add(
            .markdownLayoutPreview, "Preview",
            #selector(HexEditorActions.showMarkdownPreview(_:)), scope: markdownEditor)
        add(
            .editorTextWrapLines, "Wrap Long Lines",
            #selector(HexEditorActions.toggleWrapLines(_:)), scope: editor)
        add(.toggleFollow, "Follow", #selector(HexEditorActions.toggleFollow(_:)), scope: editor)
        add(.viewZoomIn, "Zoom In", #selector(ViewerZoomActions.zoomIn(_:)), scope: editor)
        add(.viewZoomOut, "Zoom Out", #selector(ViewerZoomActions.zoomOut(_:)), scope: editor)
        add(
            .viewActualSize, "Actual Size", #selector(ViewerZoomActions.resetZoom(_:)),
            scope: editor)
        add(
            .editorTextConvertToUTF8, "Convert to UTF-8…",
            #selector(HexEditorActions.convertToUTF8(_:)), scope: editor)
        add(.cut, "Cut", #selector(NSText.cut(_:)))
        add(.deleteSelection, "Delete", #selector(NSText.delete(_:)))
        add(
            .copyAsHex, "Copy as Hex", #selector(HexEditorActions.copyAsHex(_:)), scope: editor)
        add(
            .copyAsText, "Copy as Text", #selector(HexEditorActions.copyAsText(_:)), scope: editor)
        add(
            .insertFromFile, "Insert from File…", #selector(HexEditorActions.insertFromFile(_:)),
            scope: editor)
        add(.save, "Save", #selector(HexEditorActions.editorSave(_:)), scope: editor)
        add(.saveAs, "Save As…", #selector(HexEditorActions.editorSaveAs(_:)), scope: editor)
        add(
            .revertToSaved, "Revert to Saved",
            #selector(HexEditorActions.editorRevertToSaved(_:)), scope: editor)
        add(
            .saveSelection, "Save Selection…", #selector(HexEditorActions.saveSelection(_:)),
            scope: editor)
        add(.newBrowserTab, "New Browser Tab", #selector(AppActions.newBrowserTab(_:)))
        add(.newEditorTab, "New Editor Tab", #selector(AppActions.newEditorTab(_:)))
        add(
            .newEditorView, "New View of This Editor", #selector(AppActions.newEditorView(_:)),
            scope: editor)
        add(.closeTab, "Close Tab", #selector(MainFrameViewController.closeTab(_:)))
        add(.closeWindow, "Close Window", #selector(NSWindow.performClose(_:)))
        add(
            .toggleZoom, "Enter Single Pane Mode", #selector(MainFrameViewController.toggleZoom(_:))
        )
        add(
            .exitZoom, "Exit Single Pane Mode", #selector(MainFrameViewController.exitZoom(_:)),
            scope: .mainFrame)
        add(.nextTab, "Show Next Tab", #selector(MainFrameViewController.selectNextTab(_:)))
        add(
            .previousTab, "Show Previous Tab",
            #selector(MainFrameViewController.selectPreviousTab(_:)))
        add(
            .toggleSidebar, "Show Sidebar",
            #selector(MainFrameViewController.toggleSidebarShown(_:)))
        add(
            .togglePreviewPane, "Show Preview",
            #selector(MainFrameViewController.togglePreviewPane(_:)))
        add(
            .toggleFunctionKeys, "Show Function Keys",
            #selector(AppActions.toggleFunctionKeys(_:)))
        add(
            .moveDividerLeft, "Move Divider Left",
            #selector(MainFrameViewController.moveDividerLeft(_:)))
        add(
            .moveDividerRight, "Move Divider Right",
            #selector(MainFrameViewController.moveDividerRight(_:)))
        add(
            .equalizePanels, "Restore 50/50",
            #selector(MainFrameViewController.equalizePanels(_:)))
        add(
            .switchPanel, "Switch Panel", #selector(MainFrameViewController.switchPanel(_:)),
            scope: fileList)
        add(
            .moveTabToOtherPanel, "Move Tab to Other Panel",
            #selector(MainFrameViewController.moveTabToOtherPanel(_:)), scope: .mainFrame)
        add(
            .moveTabToNewWindow, "Move Tab to New Window",
            #selector(MainFrameViewController.moveTabToNewWindow(_:)), scope: .mainFrame)
        add(
            .mergeAllWindows, "Merge All Windows",
            #selector(AppActions.mergeAllMainWindows(_:)))
        add(.browserView, "View", #selector(BrowserActions.browserView(_:)), scope: browser)
        add(
            .browserViewInSamePanel, "View in This Panel",
            #selector(BrowserActions.browserViewInSamePanel(_:)), scope: browser)
        add(.browserEdit, "Edit", #selector(BrowserActions.browserEdit(_:)), scope: browser)
        add(.browserOpen, "Open", #selector(BrowserActions.browserOpen(_:)), scope: browser)
        add(
            .browserOpenInEditor, "Open in Hex Editor",
            #selector(BrowserActions.browserOpenInEditor(_:)), scope: pathField)
        add(
            .browserParent, "Enclosing Folder", #selector(BrowserActions.browserParent(_:)),
            scope: browser)
        add(
            .browserSelectFirst, "Select First Item",
            #selector(BrowserActions.browserSelectFirst(_:)), scope: fileList)
        add(
            .browserSelectLast, "Select Last Item",
            #selector(BrowserActions.browserSelectLast(_:)), scope: fileList)
        add(
            .browserGoToFolder, "Go to Folder…", #selector(BrowserActions.browserGoToFolder(_:)),
            scope: browser)
        add(.browserBack, "Back", #selector(BrowserActions.browserBack(_:)), scope: browser)
        add(
            .browserShowPackageContents, "Show Package Contents",
            #selector(BrowserActions.browserShowPackageContents(_:)), scope: browser)
        add(
            .browserForward, "Forward", #selector(BrowserActions.browserForward(_:)), scope: browser
        )
        add(.goHome, "Home", #selector(AppActions.goHome(_:)))
        add(.goDesktop, "Desktop", #selector(AppActions.goDesktop(_:)))
        add(.goDocuments, "Documents", #selector(AppActions.goDocuments(_:)))
        add(.goDownloads, "Downloads", #selector(AppActions.goDownloads(_:)))
        add(.goApplications, "Applications", #selector(AppActions.goApplications(_:)))
        add(.goUtilities, "Utilities", #selector(AppActions.goUtilities(_:)))
        // File operations (D51, D52, docs/spec/browser.md#file-operations-queue-and-undo); short titles, since the F-key bar shows them.
        add(
            .browserRename, "Rename…", #selector(FileCommandActions.browserRename(_:)),
            scope: browser)
        add(
            .browserCopyToOtherPanel, "Copy…",
            #selector(FileCommandActions.browserCopyToOtherPanel(_:)), scope: browser,
            accented: true)
        add(
            .browserMoveToOtherPanel, "Move…",
            #selector(FileCommandActions.browserMoveToOtherPanel(_:)), scope: browser)
        add(
            .browserNewFolder, "New Folder…", #selector(FileCommandActions.browserNewFolder(_:)),
            scope: browser)
        add(
            .browserNewFile, "New File…", #selector(FileCommandActions.browserNewFile(_:)),
            scope: browser)
        add(
            .browserTrash, "Move to Trash", #selector(FileCommandActions.browserTrash(_:)),
            scope: browser)
        add(
            .browserDeletePermanently, "Delete Immediately…",
            #selector(FileCommandActions.browserDeletePermanently(_:)), scope: browser)
        add(
            .browserToggleHidden, "Show Hidden Files",
            #selector(BrowserActions.browserToggleHidden(_:)), scope: browser)
        add(.editorFind, "Find…", #selector(HexEditorActions.editorFind(_:)), scope: editor)
        add(
            .editorFindNext, "Find Next", #selector(HexEditorActions.editorFindNext(_:)),
            scope: editor)
        add(
            .editorFindPrevious, "Find Previous",
            #selector(HexEditorActions.editorFindPrevious(_:)), scope: editor)
        add(
            .editorFindAll, "Find All", #selector(HexEditorActions.editorFindAll(_:)), scope: editor
        )
        add(
            .editorUseSelectionForFind, "Use Selection for Find",
            #selector(HexEditorActions.editorUseSelectionForFind(_:)), scope: editor)
        add(
            .editorCloseFind, "Close Find Bar", #selector(HexEditorActions.editorCloseFind(_:)),
            scope: findBar)
        add(
            .editorShowReplace, "Find and Replace…",
            #selector(HexEditorActions.editorShowReplace(_:)), scope: editor)
        add(.editorReplace, "Replace", #selector(HexEditorActions.editorReplace(_:)), scope: editor)
        add(
            .editorReplaceAndFind, "Replace & Find",
            #selector(HexEditorActions.editorReplaceAndFind(_:)), scope: editor)
        add(
            .editorReplaceAll, "Replace All", #selector(HexEditorActions.editorReplaceAll(_:)),
            scope: editor)
        add(
            .toggleInspector, "Show Inspector", #selector(HexEditorActions.toggleInspector(_:)),
            scope: editor)
        add(
            .toggleChecksum, "Calculate or Cancel CRC-32C",
            #selector(HexEditorActions.toggleChecksum(_:)), scope: editor)
        add(
            .showTestSheet, "Show Test Sheet", #selector(AppActions.showTestSheet(_:)),
            configurable: false)
        add(
            .probeFile, "Probe a Test File…", #selector(AppActions.probeFile(_:)),
            configurable: false)
        add(
            .probeFolder, "Probe a Folder…", #selector(AppActions.probeFolder(_:)),
            configurable: false)
        add(
            .resolveBookmarks, "Resolve Saved Bookmarks",
            #selector(AppActions.resolveSavedBookmarks(_:)), configurable: false)
        add(
            .showSpikeReport, "Show Spike Report", #selector(AppActions.showSpikeReport(_:)),
            configurable: false)
        add(
            .exportSpikeReport, "Export Spike Report…",
            #selector(AppActions.exportSpikeReport(_:)), configurable: false)

        registry.bind(KeyChord("x", .command), to: .cut)
        registry.bind(.insert, to: .editorInsertMode, in: editor)
        registry.bind(KeyChord(",", .command), to: .settings)
        registry.bind(KeyChord("q", .command), to: .quit)
        registry.bind(KeyChord("n", .command), to: .newWindow)
        registry.bind(KeyChord("o", .command), to: .openFile)
        // Finder's Go menu (docs/archive/reviews/Shortcuts.md).
        registry.bind(KeyChord("h", [.command, .shift]), to: .goHome)
        registry.bind(KeyChord("d", [.command, .shift]), to: .goDesktop)
        registry.bind(KeyChord("o", [.command, .shift]), to: .goDocuments)
        registry.bind(KeyChord("l", [.command, .option]), to: .goDownloads)
        registry.bind(KeyChord("a", [.command, .shift]), to: .goApplications)
        registry.bind(KeyChord("u", [.command, .shift]), to: .goUtilities)
        // Scoped to editor (matching Xcode Go to Line), leaving ⌘L free in browser.
        registry.bind(KeyChord("l", .command), to: .goToOffset, in: editor)
        registry.bind(KeyChord("t", .command), to: .newBrowserTab)
        registry.bind(KeyChord("t", [.command, .option]), to: .newEditorTab)
        registry.bind(KeyChord("w", .command), to: .closeTab)
        registry.bind(KeyChord("w", [.command, .shift]), to: .closeWindow)
        registry.bind(KeyChord("\r", [.command, .shift]), to: .toggleZoom)
        registry.bind(.escape, to: .exitZoom, in: .mainFrame)
        registry.bind(KeyChord("\t", .control), to: .nextTab)
        registry.bind(KeyChord("\t", [.control, .shift]), to: .previousTab)
        registry.bind(KeyChord("s", [.control, .command]), to: .toggleSidebar)  // as in Finder
        registry.bind(KeyChord("p", [.command, .shift]), to: .togglePreviewPane)  // as in Finder
        registry.bind(
            KeyChord(Self.keyCharacter(NSLeftArrowFunctionKey), [.control, .command]),
            to: .moveDividerLeft)
        registry.bind(
            KeyChord(Self.keyCharacter(NSRightArrowFunctionKey), [.control, .command]),
            to: .moveDividerRight)
        registry.bind(KeyChord("=", [.control, .command]), to: .equalizePanels)
        // Only in the file list, so the path field and the editor keep Tab (D46, docs/spec/workspace.md#command-registry-and-responder-chain).
        registry.bind(.tab, to: .switchPanel, in: fileList)
        registry.bind(KeyChord("\t", .shift), to: .switchPanel, in: fileList)
        // Finder's keys first, then ⌃⌘ and the command's letter where Finder has none
        // (⇧⌘ is Finder's "go to a place"), then the F-key; menus show the first
        // (docs/spec/workspace.md#command-registry-and-responder-chain).
        let controlCommand: KeyChord.Modifiers = [.control, .command]
        registry.bind(KeyChord("y", .command), to: .browserView, in: browser)  // Quick Look
        registry.bind(KeyChord("v", controlCommand), to: .browserView, in: browser)
        registry.bind(.function(3), to: .browserView, in: browser)
        registry.bind(
            KeyChord("v", [.control, .command, .shift]), to: .browserViewInSamePanel, in: browser)
        registry.bind(
            KeyChord(KeyChord.function(3).key, .shift), to: .browserViewInSamePanel, in: browser)
        registry.bind(KeyChord("e", controlCommand), to: .browserEdit, in: browser)
        registry.bind(.function(4), to: .browserEdit, in: browser)
        registry.bind(KeyChord("t", controlCommand), to: .editorModeText, in: editor)
        registry.bind(KeyChord("h", controlCommand), to: .editorModeHex, in: editor)
        registry.bind(
            KeyChord("p", [.command, .shift]), to: .markdownTogglePreview, in: markdownEditor)
        registry.bind(KeyChord("t", controlCommand), to: .editorModeText, in: quickView)
        registry.bind(KeyChord("h", controlCommand), to: .editorModeHex, in: quickView)
        for scope in [editor, quickView] {
            registry.bind(KeyChord("+", .command), to: .viewZoomIn, in: scope)
            registry.bind(KeyChord("=", .command), to: .viewZoomIn, in: scope)
            registry.bind(KeyChord("-", .command), to: .viewZoomOut, in: scope)
            registry.bind(KeyChord("0", .command), to: .viewActualSize, in: scope)
        }
        registry.bind(KeyChord("e", controlCommand), to: .browserEdit, in: quickView)
        registry.bind(.function(4), to: .browserEdit, in: quickView)
        registry.bind(KeyChord("r", controlCommand), to: .browserRename, in: browser)
        registry.bind(.function(2), to: .browserRename, in: browser)
        registry.bind(KeyChord("c", controlCommand), to: .browserCopyToOtherPanel, in: browser)
        registry.bind(.function(5), to: .browserCopyToOtherPanel, in: browser)
        registry.bind(KeyChord("m", controlCommand), to: .browserMoveToOtherPanel, in: browser)
        registry.bind(.function(6), to: .browserMoveToOtherPanel, in: browser)
        // ⇧⌘N and ⌘⌫ are Finder's.
        registry.bind(KeyChord("n", [.command, .shift]), to: .browserNewFolder, in: browser)
        registry.bind(.function(7), to: .browserNewFolder, in: browser)
        // Finder has no key for a new file; this is Total Commander's.
        registry.bind(
            KeyChord(KeyChord.function(4).key, .shift), to: .browserNewFile, in: browser)
        registry.bind(KeyChord("\u{7f}", .command), to: .browserTrash, in: browser)
        registry.bind(.function(8), to: .browserTrash, in: browser)
        registry.bind(
            KeyChord("\u{7f}", [.command, .option]), to: .browserDeletePermanently, in: browser)
        registry.bind(
            KeyChord(KeyChord.function(8).key, .shift), to: .browserDeletePermanently, in: browser)
        registry.bind(.returnKey, to: .browserOpen, in: fileList)
        registry.bind(KeyChord("\r", .command), to: .browserOpenInEditor, in: pathField)
        registry.bind(
            KeyChord(Self.keyCharacter(NSDownArrowFunctionKey), .command), to: .browserOpen,
            in: browser)
        registry.bind(
            KeyChord(Self.keyCharacter(NSUpArrowFunctionKey), .command), to: .browserParent,
            in: browser)
        registry.bind(KeyChord("\u{7f}"), to: .browserParent, in: fileList)
        // Only in the file list: text fields keep ⌘← and ⌘→ for the cursor.
        registry.bind(
            KeyChord(Self.keyCharacter(NSLeftArrowFunctionKey), .command), to: .browserSelectFirst,
            in: fileList)
        registry.bind(
            KeyChord(Self.keyCharacter(NSRightArrowFunctionKey), .command), to: .browserSelectLast,
            in: fileList)
        registry.bind(KeyChord("g", [.command, .shift]), to: .browserGoToFolder, in: browser)
        registry.bind(KeyChord(">", .command), to: .browserToggleHidden, in: browser)  // ⇧⌘.
        registry.bind(KeyChord("[", .command), to: .browserBack, in: browser)
        registry.bind(
            KeyChord(Self.keyCharacter(NSDownArrowFunctionKey), [.command, .option]),
            to: .browserShowPackageContents, in: browser)
        registry.bind(KeyChord("]", .command), to: .browserForward, in: browser)
        registry.bind(KeyChord("s", .command), to: .save, in: editor)
        registry.bind(KeyChord("s", [.command, .shift]), to: .saveAs, in: editor)
        registry.bind(KeyChord("f", .command), to: .editorFind, in: editor)
        registry.bind(KeyChord("f", [.command, .option]), to: .editorShowReplace, in: editor)
        // Primary menu shortcuts (⌘G / ⇧⌘G) are bound before secondary F3 / ⇧F3.
        registry.bind(KeyChord("g", .command), to: .editorFindNext, in: editor)
        registry.bind(KeyChord("g", [.command, .shift]), to: .editorFindPrevious, in: editor)
        registry.bind(.function(3), to: .editorFindNext, in: editor)
        registry.bind(
            KeyChord(KeyChord.function(3).key, .shift), to: .editorFindPrevious, in: editor)
        registry.bind(KeyChord("e", .command), to: .editorUseSelectionForFind, in: editor)
        registry.bind(KeyChord("i", [.command, .option]), to: .toggleInspector, in: editor)
        registry.bind(.escape, to: .editorCloseFind, in: findBar)
        return registry
    }

    private static func keyCharacter(_ key: Int) -> String {
        String(Character(UnicodeScalar(UInt32(key))!))
    }
}
