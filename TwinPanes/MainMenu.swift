import AppKit
import EditorKit
import HexViewKit
import TwinPanesCore
import WorkspaceKit

/// Builds the main menu from the command catalog. Catalog items get their key
/// equivalents from `MenuBindingUpdater`; Edit menu items are the standard AppKit ones.
@MainActor
enum MainMenu {
    static func build(
        updater: MenuBindingUpdater, recentFiles: RecentFiles, bookmarks: BookmarkList
    ) -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(item) }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        func nestedSubmenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(item) }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            return holder
        }
        func command(_ id: CommandID) -> NSMenuItem { updater.menuItem(for: id) }
        func standard(
            _ title: String, _ action: Selector, _ key: String,
            _ mask: NSEvent.ModifierFlags = .command
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mask
            return item
        }

        _ = submenu(
            "Twin Panes",
            [
                command(.about),
                .separator(),
                command(.settings),
                .separator(),
                standard("Hide Twin Panes", #selector(NSApplication.hide(_:)), "h"),
                standard(
                    "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h",
                    [.command, .option]),
                standard("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
                .separator(),
                command(.quit),
            ])
        let recent = NSMenu(title: "Open Recent")
        let recentHolder = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recentHolder.submenu = recent
        _ = submenu(
            "File",
            [
                command(.newWindow), command(.newBrowserTab), command(.newEditorTab),
                command(.newEditorView), .separator(), command(.openFile), recentHolder,
                .separator(), command(.save), command(.saveAs), command(.revertToSaved),
                command(.saveSelection),
                .separator(), command(.browserNewFolder), command(.browserNewFile),
                command(.browserRename),
                command(.browserCopyToOtherPanel), command(.browserMoveToOtherPanel),
                command(.browserTrash), command(.browserDeletePermanently),
                .separator(), command(.closeTab),
                command(.closeWindow),
            ])
        let findMenu = NSMenu(title: "Find")
        for id: CommandID in [
            .editorFind, .editorShowReplace, .editorFindNext, .editorFindPrevious,
            .editorUseSelectionForFind,
        ] {
            findMenu.addItem(command(id))
        }
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        find.submenu = findMenu
        _ = submenu(
            "Edit",
            [
                standard("Undo", #selector(HexEditorActions.undo(_:)), "z"),
                standard("Redo", #selector(HexEditorActions.redo(_:)), "z", [.command, .shift]),
                .separator(),
                command(.editorInsertMode),
                .separator(),
                command(.cut),
                standard("Copy", #selector(NSText.copy(_:)), "c"),
                command(.copyAsHex), command(.copyAsText),
                standard("Paste", #selector(NSText.paste(_:)), "v"),
                command(.insertFromFile),
                command(.deleteSelection),
                standard("Select All", #selector(NSText.selectAll(_:)), "a"),
                command(.browserSelectFirst), command(.browserSelectLast),
                .separator(),
                find,
            ])
        let marks = nestedSubmenu("Bookmarks", [])
        _ = submenu(
            "View",
            [
                command(.toggleSidebar), command(.togglePreviewPane), command(.toggleFunctionKeys),
                command(.toggleFollow),
                .separator(),
                command(.toggleZoom),
                command(.moveDividerLeft), command(.moveDividerRight), command(.equalizePanels),
                .separator(),
                command(.viewZoomIn), command(.viewZoomOut), command(.viewActualSize),
                .separator(),
                command(.nextTab), command(.previousTab), command(.switchPanel), .separator(),
                command(.browserOpen), command(.browserShowPackageContents),
                command(.browserView), command(.browserViewInSamePanel), command(.browserEdit),
                command(.browserBack), command(.browserForward),
                command(.browserToggleHidden),
                .separator(), command(.goToOffset), command(.toggleInspector), .separator(),
                command(.toggleByteBookmark), command(.nextByteBookmark),
                command(.previousByteBookmark), marks, .separator(),
                options(
                    "Bytes per Row", #selector(HexEditorActions.setBytesPerRow(_:)),
                    [("8", 8), ("16", 16), ("32", 32), ("Fit Window", 0)]),
                options(
                    "Group Bytes", #selector(HexEditorActions.setGrouping(_:)),
                    [("1", 1), ("2", 2), ("4", 4), ("8", 8)]),
                options(
                    "Byte Order", #selector(HexEditorActions.setByteOrder(_:)),
                    [("Big-Endian (File Order)", "bigEndian"), ("Little-Endian", "littleEndian")]),
                options(
                    "Offsets", #selector(HexEditorActions.setOffsetBase(_:)),
                    [("Hexadecimal", "hex"), ("Decimal", "decimal"), ("Both", "both")]),
                options(
                    "Text Column", #selector(HexEditorActions.setTextEncoding(_:)),
                    HexViewOptions.TextEncoding.allCases.map { ($0.displayName, $0.rawValue) }),
                .separator(), command(.editorModeText), command(.editorModeHex),
                nestedSubmenu(
                    "Markdown Layout",
                    [
                        command(.markdownTogglePreview),
                        .separator(),
                        command(.markdownLayoutSource),
                        command(.markdownLayoutSplit),
                        command(.markdownLayoutPreview),
                    ]),
            ])
        _ = submenu(
            "Text",
            [
                options(
                    "Encoding", #selector(HexEditorActions.readTextAsEncoding(_:)),
                    [("Automatic", EditorItem.automaticEncodingChoice)]
                        + TextEncoding.allCases.map { ($0.menuTitle, $0.rawValue) }),
                options(
                    "Line Endings", #selector(HexEditorActions.convertLineEndings(_:)),
                    LineEnding.allCases.map { ($0.menuTitle, $0.rawValue) }),
                .separator(), command(.editorTextWrapLines), .separator(),
                command(.editorTextConvertToUTF8),
            ])
        _ = submenu(
            "Go",
            [
                command(.goHome), command(.goDesktop), command(.goDocuments),
                command(.goDownloads), command(.goApplications), command(.goUtilities),
                .separator(), command(.browserParent), command(.browserGoToFolder),
            ])
        let window = submenu(
            "Window",
            [
                standard("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                standard("Zoom", #selector(NSWindow.performZoom(_:)), ""),
                .separator(), command(.moveTabToOtherPanel), command(.moveTabToNewWindow),
                command(.mergeAllWindows),
                .separator(),
                standard("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), ""),
            ])
        _ = submenu(
            "Debug",
            [
                command(.probeFile), command(.probeFolder), command(.resolveBookmarks),
                .separator(), command(.showSpikeReport), command(.exportSpikeReport),
                .separator(), command(.showTestSheet),
            ])
        NSApp.windowsMenu = window
        updater.attach(to: main)
        // Attach sets every submenu's delegate, including the two dynamic lists.
        recent.delegate = recentFiles
        marks.submenu?.delegate = bookmarks
        return main
    }

    /// A submenu of view options; the editor reads the choice from `representedObject`
    /// and puts the checkmark on the current one.
    private static func options(
        _ title: String, _ action: Selector, _ choices: [(String, Any)]
    )
        -> NSMenuItem
    {
        let menu = NSMenu(title: title)
        for (label, value) in choices {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
            item.representedObject = value
            menu.addItem(item)
        }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }
}

/// Ask the active responder each time, since a tab switch or edit can change every entry.
@MainActor
final class BookmarkList: NSObject, NSMenuDelegate {
    private let activeWindow: () -> NSWindow?

    init(activeWindow: @escaping () -> NSWindow?) {
        self.activeWindow = activeWindow
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let action = #selector(HexEditorActions.listByteBookmarks(_:))
        if let target = CommandDispatcher.target(for: action, in: activeWindow()) {
            NSApp.sendAction(action, to: target, from: menu)
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: "No Bookmarks", action: nil, keyEquivalent: "")
        }
    }
}
