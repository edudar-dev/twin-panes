import AppKit
import BrowserKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// Multiple independent main windows with shared file sessions (#23, D8, D30).
extension SmokeTest {
    func multiWindowSharedSessions(
        _ check: (Bool, String) -> Void, from first: MainWindowController
    ) async {
        guard let window = first.window else {
            check(false, "first window exists for multi-window check")
            return
        }
        let countBefore = app.windowControllers.count
        check(dispatch(KeyChord("n", .command), in: window), "⌘N dispatches new window command")
        await settle()
        guard app.windowControllers.count == countBefore + 1,
            let extra = app.windowControllers.last
        else {
            check(false, "⌘N opens an additional main window")
            return
        }
        defer {
            extra.closeWithoutAsking()
        }
        check(extra.layout !== first.layout, "⌘N creates an independent MainFrameLayout")
        check(
            extra.layout.items(in: .leftPanel).first is BrowserItem
                && extra.layout.items(in: .rightPanel).first is BrowserItem,
            "⌘N window starts with a Browser tab on each side")

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-windows-\(UUID().uuidString)", isDirectory: true)
        let fileURL = folder.appendingPathComponent("shared.txt")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("hello windows".utf8).write(to: fileURL)
        } catch {
            check(false, "create shared smoke fixture: \(error)")
            return
        }

        // Open file in the first window.
        guard let viewA = app.openFile(fileURL, in: first, startingIn: .text) else {
            check(false, "open shared file in first window")
            return
        }
        await viewA.finishTextLoad()
        let session = viewA.session
        check(app.sessions.session(for: fileURL) === session, "SessionRegistry is app-wide")

        // File › New View of This Editor is enabled for real EditorItems.
        first.layout.select(viewA.id)
        let newViewMenuItem = NSMenuItem(
            title: "New View of This Editor",
            action: #selector(AppActions.newEditorView(_:)),
            keyEquivalent: "")
        check(
            app.validateMenuItem(newViewMenuItem),
            "New View of This Editor is enabled for an EditorItem")

        // Opening an already-open file focuses the existing tab instead of duplicating.
        let refocused = app.openFile(fileURL, in: extra, startingIn: .text)
        check(
            refocused === viewA && extra.layout.allItems.compactMap { $0 as? EditorItem }.isEmpty,
            "openFile focuses existing tab across windows")

        // Explicit second view in the second window shares the same session.
        let viewB = app.newView(of: viewA, in: extra)
        await viewB.finishTextLoad()
        check(viewB !== viewA && viewB.session === session, "second view shares the same session")
        check(viewB.mode == .hex && viewB.textView == nil, "new view uses Hex beside Text")
        check(session.viewCount == 2, "session tracks both attached views")

        await settle()
        guard
            let control = Self.view(in: viewB.viewController.view, id: "editorMode")
                as? NSSegmentedControl
        else {
            check(false, "second window has a mode switch")
            return
        }
        check(
            control.selectedSegment == 1 && !control.isEnabled(forSegment: 0)
                && control.visibleRect.contains(control.bounds) && !control.bounds.isEmpty,
            "Hex selected and Text unavailable in the second window")

        // openFile prefers the view in the requested window when both show the session.
        check(
            app.openFile(fileURL, in: extra, startingIn: .text) === viewB,
            "openFile prefers the existing view in the target window")

        // Outside-change prompt selection skips unselected tabs and sheet-blocked windows.
        let browserInFirst =
            first.layout.items(in: .leftPanel).first { $0 is BrowserItem }
            ?? first.layout.items(in: .rightPanel).first { $0 is BrowserItem }
        if let browserInFirst {
            first.layout.select(browserInFirst.id)
            await settle()
            check(
                viewA.viewController.viewIfLoaded?.window == nil
                    && viewB.viewController.viewIfLoaded?.window === extra.window,
                "unselected tab is detached while the other window's view stays visible")
            check(
                viewA.shouldPresentOutsideChange?() == false
                    && viewB.shouldPresentOutsideChange?() == true,
                "outside-change prompt skips unselected tab and picks the visible view")
            first.layout.select(viewA.id)
            await settle()
        } else {
            check(false, "first window has a browser tab to hide viewA")
        }
        if let firstWindow = first.window, let extraWindow = extra.window {
            let blocker = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                styleMask: [.titled], backing: .buffered, defer: true)
            firstWindow.beginSheet(blocker) { _ in }
            await settle()
            check(
                firstWindow.attachedSheet === blocker && extraWindow.attachedSheet == nil,
                "sheet blocks only the first window")
            check(
                viewA.shouldPresentOutsideChange?() == false
                    && viewB.shouldPresentOutsideChange?() == true,
                "outside-change prompt skips a sheet-blocked window and picks the clear one")
            firstWindow.endSheet(blocker)
            await settle()
        }

        // Shared edit, dirty state, undo, and save across windows.
        do {
            try session.replace(
                0..<5, with: Data("HELLO".utf8), selectionBefore: 0..<5, selectionAfter: 5..<5)
        } catch {
            check(false, "edit shared session: \(error)")
            return
        }
        await viewA.finishTextLoad()
        await viewB.finishTextLoad()
        check(
            viewA.isDirty && viewB.isDirty
                && viewA.textView?.string == "HELLO windows"
                && (try? viewB.read(0..<13)) == Data("HELLO windows".utf8),
            "shared edits and dirty state sync across windows")

        // Closing a non-final view does not prompt or close the session.
        check(
            app.closeCoordinator.dirtySessions(closing: [viewA]).isEmpty,
            "closing a non-final view does not prompt")
        viewA.willClose()
        first.layout.remove(viewA.id)
        check(
            !session.isClosed && session.isDirty && session.viewCount == 1
                && app.sessions.session(for: fileURL) === session,
            "closing a non-final view keeps the session alive and dirty")

        // Undo from the remaining view clears dirty state; closing the last view closes session.
        check(control.isEnabled(forSegment: 0), "closing the Text view enables Text")
        viewB.setMode(.text)
        await viewB.finishTextLoad()
        check(viewB.textView?.string == "HELLO windows", "remaining view can take over Text")
        check(viewB.session.undo() != nil, "undo works from the remaining view")
        await viewB.finishTextLoad()
        check(!viewB.isDirty && viewB.textView?.string == "hello windows", "undo syncs back")

        // Re-dirty to verify last-view close workflow detection.
        _ = viewB.session.redo()
        check(
            app.closeCoordinator.dirtySessions(closing: [viewB]).count == 1,
            "closing the last dirty view triggers the close workflow")
        do {
            try await viewB.save()
        } catch {
            check(false, "save shared session: \(error)")
            return
        }
        check(
            !viewB.isDirty && (try? Data(contentsOf: fileURL)) == Data("HELLO windows".utf8),
            "saving from the remaining view writes shared edits")
        viewB.willClose()
        extra.layout.remove(viewB.id)
        check(
            session.isClosed && app.sessions.session(for: fileURL) == nil,
            "closing the last view closes the session and removes it from SessionRegistry")
    }
}
