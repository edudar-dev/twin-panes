import AppKit
import BrowserKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// File operations with real keys and real sheets (D52, D54, docs/spec/browser.md#file-operations-queue-and-undo): F5,
    /// the conflict sheet, F6, F2, F7, F8 and undo, ⇧F8. Everything happens in a temp
    /// folder; what went to the real Trash is removed at the end.
    func fileOperations(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    )
        async
    {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(
            "smoke-ops-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("src", isDirectory: true)
        let destination = root.appendingPathComponent("dest", isDirectory: true)
        defer {
            if let window = controller.window { closeLeftoverSheet(on: window) }
            removeWhatWentToTheTrash()
            try? fm.removeItem(at: root)
        }
        do {
            try fm.createDirectory(
                at: source.appendingPathComponent("docs"), withIntermediateDirectories: true)
            try fm.createDirectory(
                at: source.appendingPathComponent("merge"), withIntermediateDirectories: true)
            try fm.createDirectory(
                at: destination.appendingPathComponent("merge"), withIntermediateDirectories: true)
            try Data("alpha".utf8).write(to: source.appendingPathComponent("a.txt"))
            try Data("beta".utf8).write(to: source.appendingPathComponent("b.txt"))
            try Data("x".utf8).write(to: source.appendingPathComponent("docs/x.txt"))
            try Data("y".utf8).write(to: source.appendingPathComponent("merge/y.txt"))
            try Data("x".utf8).write(to: destination.appendingPathComponent("merge/x.txt"))
        } catch {
            return check(false, "make the file operations' folders: \(error)")
        }
        let layout = controller.layout
        let base = operationTally.count
        guard let window = controller.window,
            let left = layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let right = layout.selectedItem(in: .rightPanel) as? BrowserItem
        else { return check(false, "the window shows two browsers") }
        let (leftFolder, rightFolder, activePanel) = (left.folder, right.folder, layout.activePanel)
        layout.activate(.leftPanel)
        left.go(to: source)
        right.go(to: destination)
        await left.listed()
        await right.listed()
        let toolbarHasActivity =
            window.toolbar?.items.contains { $0.itemIdentifier == .toggleOperations } ?? false
        check(toolbarHasActivity, "the toolbar has the activity popover button")
        await reopenOperationsPopover(check, in: controller.frameController)
        await runFileOperations(
            check, left: left, source: source, destination: destination, window: window, base: base)
        await finishAndCleanTrash(on: window)
        // The checks after these expect the window as it was.
        left.go(to: leftFolder)
        right.go(to: rightFolder)
        await left.listed()
        await right.listed()
        layout.activate(activePanel)
        window.makeFirstResponder(left.preferredFirstResponder)
    }

    /// The popover's fade takes about half a second and longer on a loaded machine, so
    /// each step waits for the state it needs. Leaves the popover closed.
    private func reopenOperationsPopover(
        _ check: (Bool, String) -> Void, in frame: MainFrameViewController
    ) async {
        // AppKit drives the fade from the display link: with the display asleep it
        // never finishes.
        let animated = frame.animatesOperationsPopover
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { frame.animatesOperationsPopover = false }
        defer { frame.animatesOperationsPopover = animated }
        var closeCount = 0
        let onClose = frame.onOperationsPopoverClose
        frame.onOperationsPopoverClose = {
            closeCount += 1
            onClose?()
        }
        defer { frame.onOperationsPopoverClose = onClose }

        // Exercise dismissal before operations can schedule an automatic hide.
        // AppKit's display link can stall even with the display awake.
        let animateClicks = frame.animatesOperationsPopover
        frame.animatesOperationsPopover = false
        frame.showOperationsPopover()
        guard await becomes({ frame.isOperationsPopoverShown }) else {
            return check(false, "the operations popover opens before dismissal")
        }
        let beforeDismissal = closeCount
        frame.hideOperationsPopover()
        let dismissed = await becomes {
            closeCount > beforeDismissal && !frame.isOperationsPopoverShown
        }
        check(dismissed, "the operations popover closes")
        guard dismissed else { return }
        frame.animatesOperationsPopover = animateClicks
        // Real clicks: the transient popover closes on mouse-down, which calling the
        // toggle directly never goes through.
        let window = frame.view.window
        let item = window?.toolbar?.items.first { $0.itemIdentifier == .toggleOperations }
        let routedTarget = item?.target
        // macOS 15 disables a toolbar button with no explicit target while its app is
        // inactive, as the smoke test's always is; a real click activates the app first.
        if #unavailable(macOS 26) {
            item?.target = frame
            item?.isEnabled = true
        }
        defer { item?.target = routedTarget }
        guard let window, let button = activityButton(in: window),
            await becomes({ button.isEnabled })
        else {
            return check(false, "the toolbar's activity button is on screen and enabled")
        }
        var clicks = 0
        func clickButton() {
            clicks += 1
            click(button, in: window, number: clicks)
        }
        clickButton()
        check(
            await becomes({ frame.isOperationsPopoverShown }),
            "the activity toolbar button reopens the operations popover")

        var closesBefore = closeCount
        clickButton()
        let closed = await becomes { closeCount > closesBefore }
        check(
            closed && !frame.isOperationsPopoverShown,
            "a click on the activity button closes the popover for good")

        clickButton()
        guard await becomes({ frame.isOperationsPopoverShown }) else {
            return check(false, "a click opens the popover again")
        }
        closesBefore = closeCount
        clickButton()
        clickButton()
        // Unanimated, the first click has already closed it and the second reopened it.
        let reopened = await becomes {
            closeCount > closesBefore && frame.isOperationsPopoverShown
        }
        check(reopened, "a second click while the popover fades out reopens it")

        // What auto-hide and then a newly started operation ask of the frame.
        closesBefore = closeCount
        frame.hideOperationsPopover()
        frame.showOperationsPopover()
        let shownAgain = await becomes {
            closeCount > closesBefore && frame.isOperationsPopoverShown
        }
        check(shownAgain, "a new operation while the popover auto-hides shows it again")

        frame.hideOperationsPopover()
        check(
            await becomes({ !frame.isOperationsPopoverShown }),
            "the operations popover closes again")
    }

    private func activityButton(in window: NSWindow) -> NSButton? {
        func find(in view: NSView) -> NSButton? {
            if let button = view as? NSButton,
                button.action == #selector(MainFrameViewController.toggleOperationsPopover(_:))
            {
                return button
            }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        // The toolbar is outside the content view.
        return window.contentView?.superview.flatMap { find(in: $0) }
    }

    /// Posts the mouse-down and mouse-up of one click; `number` pairs them.
    private func click(_ button: NSButton, in window: NSWindow, number: Int) {
        let bounds = button.convert(button.bounds, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: bounds.midX, y: bounds.midY),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: number,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private func becomes(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            await settle(milliseconds: 20)
        }
        return condition()
    }

    private func runFileOperations(
        _ check: (Bool, String) -> Void, left: BrowserItem, source: URL, destination: URL,
        window: NSWindow, base: Int
    ) async {
        let fm = FileManager.default
        func select(_ names: [String]) { Self.select(names, in: left, window: window) }
        func exists(_ url: URL, _ path: String) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent(path).path)
        }

        // F5: the sheet offers the other panel's folder; Return copies.
        select(["a.txt", "docs"])
        check(dispatch(.function(5), in: window), "F5 dispatched")
        let field = sheetField(of: window)
        check(
            field?.stringValue == destination.standardizedFileURL.path,
            "F5's sheet offers the other panel's folder: \(field?.stringValue ?? "no sheet")")
        confirm("Copy", inSheetOf: window)
        guard await sheetClosed(on: window) else {
            return check(false, "Return confirms F5's sheet")
        }
        await operationsFinished(count: base + 1)
        check(
            (try? String(contentsOf: destination.appendingPathComponent("a.txt"), encoding: .utf8))
                == "alpha" && exists(destination, "docs/x.txt"),
            "F5 copies the selection to the other panel: \(Self.queueReport(app.fileOperations.queue, base: base)), sheet \(window.attachedSheet.map { Self.labels(in: $0.contentView ?? NSView()).joined(separator: " | ") } ?? "none")"
        )

        // F5 again: the conflict sheet; Keep Both for all.
        select(["a.txt", "docs"])
        _ = dispatch(.function(5), in: window)
        confirm("Copy", inSheetOf: window)
        // Apply to All covers one kind: the file and the folder each ask once.
        var asked = 0
        while asked < 2, await sheetTitled("already exists", on: window) {
            let sheet = window.attachedSheet
            clickCheckbox("Apply to All", inSheetOf: window)
            clickButton("Keep Both", inSheetOf: window)
            asked += 1
            await waitForSheetChange(from: sheet, on: window)
        }
        check(asked == 2, "taken names bring up the conflict sheet, once per kind: \(asked)")
        await operationsFinished(count: base + 2)
        check(
            exists(destination, "a 2.txt") && exists(destination, "docs 2/x.txt"),
            "Keep Both, applied to all, copies under the next names")

        // F6 with Replace: the moved file takes the old one's place, which goes to the Trash.
        select(["a.txt"])
        _ = dispatch(.function(6), in: window)
        confirm("Move", inSheetOf: window)
        if await sheetTitled("already exists", on: window) {
            let sheet = window.attachedSheet
            clickButton("Replace", inSheetOf: window)
            await waitForSheetChange(from: sheet, on: window)
        }
        await operationsFinished(count: base + 3)
        check(
            !exists(source, "a.txt") && exists(destination, "a.txt"),
            "F6 with Replace moves the file over the old one")

        // F5 with Merge: copying a folder over an existing folder keeps existing files too.
        select(["merge"])
        _ = dispatch(.function(5), in: window)
        confirm("Copy", inSheetOf: window)
        if await sheetTitled("already exists", on: window) {
            let sheet = window.attachedSheet
            clickButton("Merge", inSheetOf: window)
            await waitForSheetChange(from: sheet, on: window)
        }
        await operationsFinished(count: base + 4)
        check(
            exists(destination, "merge/x.txt") && exists(destination, "merge/y.txt"),
            "Merge keeps existing files and copies new ones")

        // F5 copy followed by ⌘Z moves the copied item to the Trash.
        select(["b.txt"])
        _ = dispatch(.function(5), in: window)
        confirm("Copy", inSheetOf: window)
        guard await sheetClosed(on: window) else {
            return check(false, "Return confirms F5's sheet for copy-undo")
        }
        await operationsFinished(count: base + 5)
        check(exists(destination, "b.txt"), "F5 copies b.txt to the other panel")
        await undo(
            check, expectingTitle: "Undo Copy of “b.txt”", operationCount: base + 6, in: window)
        check(!exists(destination, "b.txt"), "⌘Z after a copy moves the copied item to the Trash")

        await renameAndNewFolder(
            check, left: left, source: source, window: window, base: base + 6)
        await trashAndDelete(
            check, left: left, source: source, window: window, base: base + 8, select: select)
        await newFile(check, left: left, source: source, window: window, base: base + 11)
    }

    /// New File (D73, docs/spec/browser.md#file-operations-queue-and-undo): the menu item and
    /// ⇧F4 both ask for a name, and confirming makes "untitled.txt" selected and open in Text
    /// in the opposite panel, where the first typed character adds the final line ending.
    private func newFile(
        _ check: (Bool, String) -> Void, left: BrowserItem, source: URL, window: NSWindow,
        base: Int
    ) async {
        let file = source.appendingPathComponent("untitled.txt")
        Self.select(["b.txt"], in: left, window: window)
        check(
            performMenuItem(#selector(FileCommandActions.browserNewFile(_:)), in: window),
            "File › New File… is enabled in a browser")
        check(await sheetTitled("New file in", on: window), "File › New File… asks for a name")
        clickButton("Cancel", inSheetOf: window)
        guard await sheetClosed(on: window) else {
            return check(false, "Cancel dismisses the New File sheet")
        }
        check(dispatch(.function(4, .shift), in: window), "⇧F4 dispatched in a browser")
        guard await sheetTitled("New file in", on: window), let field = sheetField(of: window)
        else { return check(false, "⇧F4 asks for a name") }
        check(
            field.stringValue == "untitled.txt"
                && field.currentEditor()?.selectedRange == NSRange(location: 0, length: 8),
            "the sheet is prefilled \"untitled.txt\" with the stem selected")
        confirm("Create", inSheetOf: window)
        await operationsFinished(count: base + 1)
        for _ in 0..<100 {
            if left.selectedName == "untitled.txt" { break }
            await settle(milliseconds: 20)
        }
        let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
        check(
            size == 0 && left.selectedName == "untitled.txt",
            "New File makes an empty file and selects it")
        guard let controller = app.controller(containing: left.id) else {
            return check(false, "the browser is in a window")
        }
        var editor: EditorItem?
        for _ in 0..<100 {
            editor = controller.layout.selectedItem(in: .rightPanel) as? EditorItem
            if editor?.url.lastPathComponent == "untitled.txt" { break }
            await settle(milliseconds: 20)
        }
        guard let editor, editor.url.lastPathComponent == "untitled.txt" else {
            return check(false, "New File opens the file in the opposite panel")
        }
        defer {
            editor.willClose()
            controller.layout.remove(editor.id)
            try? FileManager.default.removeItem(at: file)
        }
        await editor.finishTextLoad()
        guard editor.mode == .text, let textView = editor.textView,
            window.makeFirstResponder(textView)
        else { return check(false, "New File opens the empty file in Text") }
        type("x", in: window)
        check(textView.string == "x\n", "the first typed character adds the line ending")
        check(
            menu(#selector(HexEditorActions.editorSave(_:)), key: "s", in: window),
            "⌘S saves the new file")
        await waitFor { !editor.isDirty && !editor.isSaving }
        let bytes = try? Data(contentsOf: file)
        check(
            bytes == Data("x\n".utf8),
            "the new file holds the character and LF: \(String(describing: bytes))")
    }

    /// Chooses the main-menu item for `action` as AppKit does for a key window: the first
    /// object in the first responder's chain that implements the action validates and
    /// performs it. For items without a key, which `menu(_:key:in:)` can't find.
    private func performMenuItem(_ action: Selector, in window: NSWindow) -> Bool {
        guard
            let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items)
                .first(where: { $0.action == action })
        else { return false }
        var responder = window.firstResponder
        while let current = responder, !current.responds(to: action) {
            responder = current.nextResponder
        }
        guard let target = responder,
            (target as? NSMenuItemValidation)?.validateMenuItem(item) ?? true
        else { return false }
        return target.tryToPerform(action, with: item)
    }

    /// F2 renames "docs"; F7 makes a folder, which ends up selected.
    private func renameAndNewFolder(
        _ check: (Bool, String) -> Void, left: BrowserItem, source: URL, window: NSWindow,
        base: Int
    ) async {
        let fm = FileManager.default
        Self.select(["docs"], in: left, window: window)
        _ = dispatch(.function(2), in: window)
        sheetField(of: window)?.stringValue = "renamed"
        confirm("Rename", inSheetOf: window)
        await operationsFinished(count: base + 1)
        for _ in 0..<100 {
            if left.selectedName == "renamed" { break }
            await settle(milliseconds: 20)
        }
        check(
            fm.fileExists(atPath: source.appendingPathComponent("renamed/x.txt").path)
                && left.selectedName == "renamed",
            "F2 renames and selects the new name (selected: \(left.selectedName ?? "nil"))")
        _ = dispatch(.function(7), in: window)
        sheetField(of: window)?.stringValue = "made"
        confirm("Create", inSheetOf: window)
        await operationsFinished(count: base + 2)
        for _ in 0..<100 {
            if left.selectedName == "made" { break }
            await settle(milliseconds: 20)
        }
        check(
            fm.fileExists(atPath: source.appendingPathComponent("made").path)
                && left.selectedName == "made",
            "F7 makes a folder and selects it")
    }

    /// F8 trashes "made" and ⌘Z puts it back; ⇧F8 deletes "renamed" after ⌘D.
    private func trashAndDelete(
        _ check: (Bool, String) -> Void, left: BrowserItem, source: URL, window: NSWindow,
        base: Int, select: ([String]) -> Void
    ) async {
        let made = source.appendingPathComponent("made")
        let fm = FileManager.default
        select(["made"])
        _ = dispatch(.function(8), in: window)
        await operationsFinished(count: base + 1)
        check(!fm.fileExists(atPath: made.path), "F8 moves the folder to the Trash")
        await undo(
            check, expectingTitle: "Undo Move to Trash", operationCount: base + 2, in: window)
        check(fm.fileExists(atPath: made.path), "⌘Z puts it back from the Trash")

        select(["renamed"])
        check(dispatch(KeyChord.function(8, .shift), in: window), "⇧F8 dispatched")
        let confirm = window.attachedSheet
        pressKey("d", modifiers: .command, inSheetOf: window)
        await operationsFinished(count: base + 3)
        check(
            confirm != nil && !fm.fileExists(atPath: source.appendingPathComponent("renamed").path),
            "⇧F8 deletes after its confirmation")
    }

    // MARK: Helpers

    /// What the queue holds since `base`, for a failed check's message.
    private static func queueReport(_ queue: FileOperationQueue, base: Int) -> String {
        queue.operations.dropFirst(base).map { operation in
            "\(operation.request) → \(operation.result.map { "failures \($0.failures), cancelled \($0.wasCancelled)" } ?? "running")"
        }.joined(separator: "; ")
    }

    /// Selects `names` in `browser`'s file list, its first responder; row 0 is "..".
    private static func select(_ names: [String], in browser: BrowserItem, window: NSWindow) {
        guard let table = browser.preferredFirstResponder as? NSTableView else { return }
        let rows = names.compactMap { name in
            browser.entries.firstIndex { $0.name == name }.map { $0 + 1 }
        }
        window.makeFirstResponder(table)
        table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
    }

    /// Waits for every queued operation, and for the sheets they were asked on to close.
    /// Waits until the queue has held `count` operations in all (a confirmed sheet queues its
    /// operation a moment later), then for all of them to finish.
    /// Gives up after about 10 s, so an operation stuck on an unanswered sheet fails its
    /// check instead of the whole run.
    func operationsFinished(count: Int) async {
        let queue = app.fileOperations.queue
        for _ in 0..<500 {
            if operationTally.count >= count, queue.operations.allSatisfy({ $0.result != nil }) {
                break
            }
            await settle(milliseconds: 20)
        }
        await settle(milliseconds: 50)
    }

    private func sheetField(of window: NSWindow) -> NSTextField? {
        window.attachedSheet?.contentView.flatMap { Self.view(in: $0, id: "operationSheetField") }
            as? NSTextField
    }

    private func sheetTitled(_ text: String, on window: NSWindow) async -> Bool {
        for _ in 0..<200 {
            if let content = window.attachedSheet?.contentView,
                Self.labels(in: content).contains(where: { $0.contains(text) })
            {
                return true
            }
            await settle(milliseconds: 20)
        }
        return false
    }

    private static func labels(in view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? [])
            + view.subviews.flatMap { labels(in: $0) }
    }

    private static func buttons(in view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    private func clickButton(_ title: String, inSheetOf window: NSWindow) {
        guard let content = window.attachedSheet?.contentView else { return }
        Self.buttons(in: content).first { $0.title == title }?.performClick(nil)
    }

    private func clickCheckbox(_ title: String, inSheetOf window: NSWindow) {
        guard let content = window.attachedSheet?.contentView else { return }
        Self.buttons(in: content).first { $0.title == title }?.state = .on
    }

    /// Return in a sheet: clicks its confirming button, the one bound to Return. Found by
    /// its title, since an alert binds Return to its first button only as it lays out.
    private func confirm(_ title: String, inSheetOf window: NSWindow) {
        clickButton(title, inSheetOf: window)
    }

    /// A key in a sheet as AppKit routes key equivalents there: to the button bound to it.
    private func pressKey(
        _ key: String, modifiers: NSEvent.ModifierFlags, inSheetOf window: NSWindow
    ) {
        guard let content = window.attachedSheet?.contentView else { return }
        Self.buttons(in: content).first {
            $0.keyEquivalent == key && $0.keyEquivalentModifierMask.contains(modifiers)
        }?.performClick(nil)
    }

    /// Whether the sheet a key closed is gone; one that stays is closed here, so the
    /// checks after it aren't blocked.
    private func sheetClosed(on window: NSWindow) async -> Bool {
        for _ in 0..<50 where window.attachedSheet != nil { await settle(milliseconds: 20) }
        guard window.attachedSheet == nil else {
            closeLeftoverSheet(on: window)
            return false
        }
        return true
    }

    /// Waits until `sheet` is no longer `window.attachedSheet` (dismissed or replaced).
    private func waitForSheetChange(from sheet: NSWindow?, on window: NSWindow) async {
        guard let sheet else { return }
        for _ in 0..<100 {
            if window.attachedSheet !== sheet { break }
            await settle(milliseconds: 20)
        }
    }

    /// Triggers Edit › Undo through the responder chain and waits for the undo operation.
    private func undo(
        _ check: (Bool, String) -> Void, expectingTitle title: String, operationCount: Int,
        in window: NSWindow
    ) async {
        let undoAction = #selector(HexEditorActions.undo(_:))
        let item = NSMenuItem(title: "Undo", action: undoAction, keyEquivalent: "")
        let handler = CommandDispatcher.target(for: undoAction, in: window)
        let canUndo = (handler as? NSMenuItemValidation)?.validateMenuItem(item) ?? false
        check(canUndo && item.title == title, "Edit › Undo reads \(item.title)")
        guard canUndo else { return }
        NSApp.sendAction(undoAction, to: handler, from: nil)
        for _ in 0..<200 {
            if app.fileOperations.history.nextRedo != nil { break }
            await settle(milliseconds: 20)
        }
        await operationsFinished(count: operationCount)
    }

    /// Closes a sheet a failed check left open, so the checks after it aren't blocked.
    private func closeLeftoverSheet(on window: NSWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
    }

    /// Cancels any still-running or waiting operations and awaits their finish before
    /// cleaning the Trash, so failed or early-return paths leave nothing in-flight.
    private func finishAndCleanTrash(on window: NSWindow) async {
        closeLeftoverSheet(on: window)
        let pending = app.fileOperations.queue.operations.filter { $0.result == nil }
        for operation in pending { operation.cancel() }
        for operation in pending { _ = await operation.finished() }
        removeWhatWentToTheTrash()
    }

    /// The smoke test never leaves anything in the user's Trash: everything its
    /// operations sent there is removed for good.
    private func removeWhatWentToTheTrash() {
        for operation in app.fileOperations.queue.operations {
            let trashed: [TrashedItem] =
                switch operation.result {
                case .trashed(let outcome): outcome.trashed
                case .copied(let outcome): outcome.replaced
                case .moved(let outcome): outcome.replaced
                default: []
                }
            for item in trashed { try? FileManager.default.removeItem(at: item.trashed) }
        }
    }
}

/// How many operations the queue has held since the smoke test started counting. A
/// finished operation leaves the queue once its strip row is dismissed, so the queue's
/// own count can't say how many have run.
@MainActor
final class OperationTally {
    private var seen: Set<QueuedOperation.ID> = []
    /// Keeps the observation alive. Two modules name their token type ObservationToken.
    private var token: AnyObject?

    init(queue: FileOperationQueue) {
        note(queue)
        token = queue.observe { [weak self, weak queue] in
            guard let queue else { return }
            self?.note(queue)
        }
    }

    var count: Int { seen.count }

    private func note(_ queue: FileOperationQueue) {
        seen.formUnion(queue.operations.map(\.id))
    }
}

extension SmokeTest {
    /// One tally for the whole run, started on first use.
    @MainActor private static var tally: OperationTally?

    var operationTally: OperationTally {
        if let tally = Self.tally { return tally }
        let tally = OperationTally(queue: app.fileOperations.queue)
        Self.tally = tally
        return tally
    }
}
