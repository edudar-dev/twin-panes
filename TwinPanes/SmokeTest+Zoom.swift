import AppKit
import BrowserKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// Verifies per-tab zoom (`⌘+`/`⌘=`, `⌘-`, `⌘0`) across browser focus, text editor,
    /// hex viewer, and Quick View in the running app (issue #188).
    func viewerZoom(_ check: (Bool, String) -> Void, in first: MainWindowController) async {
        guard let window = first.window else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-zoom-\(UUID().uuidString)", isDirectory: true)
        guard
            (try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)) != nil
        else { return check(false, "create the Zoom smoke directory") }
        defer { try? FileManager.default.removeItem(at: folder) }

        let textURL = folder.appendingPathComponent("sample.txt")
        let otherURL = folder.appendingPathComponent("other.txt")
        let lines = (0..<60).map { "line \($0): zoom smoke test content" }.joined(separator: "\n")
        guard (try? Data(lines.utf8).write(to: textURL)) != nil,
            (try? Data("other pane text\n".utf8).write(to: otherURL)) != nil
        else { return check(false, "write Zoom smoke files") }

        // Browser focus: View > Zoom menu items are disabled.
        let zoomInMenu = menuItem(withAction: #selector(ViewerZoomActions.zoomIn(_:)))
        let zoomOutMenu = menuItem(withAction: #selector(ViewerZoomActions.zoomOut(_:)))
        let actualSizeMenu = menuItem(withAction: #selector(ViewerZoomActions.resetZoom(_:)))
        check(
            zoomInMenu != nil && zoomOutMenu != nil && actualSizeMenu != nil,
            "View menu has Zoom In, Zoom Out, and Actual Size items")
        check(
            !isCommandEnabled(#selector(ViewerZoomActions.zoomIn(_:)), in: window),
            "Zoom In is disabled while a browser tab has focus")

        await editorZoom(check, textURL: textURL, otherURL: otherURL)
        await quickViewZoom(check, folder: folder, textURL: textURL, in: first)
    }

    private func editorZoom(
        _ check: (Bool, String) -> Void, textURL: URL, otherURL: URL
    ) async {
        // Open two editor tabs to verify per-tab isolation and Text + Hex zoom.
        guard let item = app.openFile(textURL),
            let other = app.openFile(otherURL),
            let host = app.controller(containing: item.id),
            let editorWindow = host.window
        else { return check(false, "open files for Zoom smoke test") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
            other.willClose()
            host.layout.remove(other.id)
        }
        await item.finishTextLoad()
        await other.finishTextLoad()
        host.layout.select(item.id)
        if let responder = item.preferredFirstResponder {
            editorWindow.makeFirstResponder(responder)
        }
        editorWindow.layoutIfNeeded()

        let baseSize = CGFloat(EditorSettings.defaultFontSize)
        let textPointSize: () -> CGFloat = {
            (item.textView?.typingAttributes[.font] as? NSFont)?.pointSize ?? 0
        }
        check(
            isCommandEnabled(#selector(ViewerZoomActions.zoomIn(_:)), in: editorWindow),
            "Zoom In is enabled while a text editor has focus")
        check(
            dispatch(KeyChord("+", .command), in: editorWindow),
            "⌘+ dispatches Zoom In in text editor")
        check(
            item.zoom == ViewerZoom(percent: 110)
                && abs(textPointSize() - baseSize * 1.1) < 0.05,
            "⌘+ zooms text editor to 110%")
        check(
            dispatch(KeyChord("=", .command), in: editorWindow),
            "⌘= dispatches Zoom In without Shift")
        check(
            item.zoom == ViewerZoom(percent: 120) && other.zoom == .actualSize,
            "⌘= zooms to 120% without affecting another tab")
        check(
            dispatch(KeyChord("-", .command), in: editorWindow),
            "⌘- dispatches Zoom Out")
        check(item.zoom == ViewerZoom(percent: 110), "⌘- steps back to 110%")

        // Switch to Hex mode and verify Hex viewer zoom and Actual Size reset.
        item.setMode(.hex)
        if let responder = item.preferredFirstResponder {
            editorWindow.makeFirstResponder(responder)
        }
        editorWindow.layoutIfNeeded()
        check(
            abs(item.hexView.font.pointSize - baseSize * 1.1) < 0.05,
            "Hex viewer reflects tab's 110% zoom")
        check(
            dispatch(KeyChord("+", .command), in: editorWindow),
            "⌘+ zooms Hex viewer to 120%")
        check(
            item.zoom == ViewerZoom(percent: 120)
                && abs(item.hexView.font.pointSize - baseSize * 1.2) < 0.05,
            "Hex viewer font scaled to 120%")
        check(
            dispatch(KeyChord("0", .command), in: editorWindow),
            "⌘0 dispatches Actual Size in Hex viewer")
        check(
            item.zoom == .actualSize && abs(item.hexView.font.pointSize - baseSize) < 0.05,
            "⌘0 resets Hex viewer to 100%")
    }

    private func quickViewZoom(
        _ check: (Bool, String) -> Void, folder: URL, textURL: URL, in first: MainWindowController
    ) async {
        // Quick View text & hex zoom via F3 from browser.
        guard let window = first.window,
            let browser = first.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "locate left browser for Quick View zoom") }
        let savedFolder = browser.folder
        defer { browser.go(to: savedFolder) }
        browser.go(to: folder)
        await browser.listed()
        first.layout.select(browser.id)
        window.makeFirstResponder(table)
        select(name: textURL.lastPathComponent, in: browser, table: table)
        _ = dispatch(.function(3), in: window)
        guard let quickView = first.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        else { return check(false, "F3 opens Quick View for zoom check") }
        defer {
            quickView.willClose()
            first.layout.remove(quickView.id)
            first.layout.select(browser.id)
            window.makeFirstResponder(table)
        }
        first.layout.select(quickView.id)
        if let responder = quickView.preferredFirstResponder {
            window.makeFirstResponder(responder)
        }
        window.layoutIfNeeded()
        check(
            dispatch(KeyChord("+", .command), in: window)
                && quickView.zoom == ViewerZoom(percent: 110),
            "⌘+ zooms Quick View text viewer to 110%")
        check(
            dispatch(KeyChord("h", [.control, .command]), in: window)
                && quickView.activeMode == .hex,
            "⌃⌘H switches Quick View to Hex mode")
        if let responder = quickView.preferredFirstResponder {
            window.makeFirstResponder(responder)
        }
        check(
            dispatch(KeyChord("0", .command), in: window)
                && quickView.zoom == .actualSize,
            "⌘0 resets Quick View hex viewer to 100%")
    }

    private func menuItem(withAction action: Selector) -> NSMenuItem? {
        func find(in menu: NSMenu?) -> NSMenuItem? {
            guard let menu else { return nil }
            for item in menu.items {
                if item.action == action { return item }
                if let match = find(in: item.submenu) { return match }
            }
            return nil
        }
        return find(in: NSApp.mainMenu)
    }

    private func isCommandEnabled(_ action: Selector, in window: NSWindow) -> Bool {
        guard let target = CommandDispatcher.target(for: action, in: window) else { return false }
        let probe = NSMenuItem(title: "", action: action, keyEquivalent: "")
        if let validator = target as? NSMenuItemValidation {
            return validator.validateMenuItem(probe)
        }
        return true
    }
}
