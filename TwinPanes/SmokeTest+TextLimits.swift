import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// The text mode and Replace All at their limits in the running app (D72, docs/spec/editors.md#editable-text-mode): a file at the size threshold, and a span rewrite over a large file in Hex.
extension SmokeTest {
    /// D-a's memory budget: footprint growth for a UTF-8 file at the threshold.
    private static let textFootprintBudget: UInt64 = 256_000_000
    private static let lineByteCount = 80
    private static let searched = "needle"
    private static let replacement = "pin"
    private static let pageByteCount = 4096
    private static let smallFileByteCount = 4096
    private static let hexSampleByteCount = 256 * 1024 * 1024
    private static let replaceDeadline = Duration.seconds(60)

    func textModeAtTheThreshold(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    ) async {
        guard let window = controller.window else { return check(false, "a window for Text") }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-threshold-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let byteCount = Int(TextModeLimits.fileByteCount)
        let padding = Self.lineByteCount - Self.searched.utf8.count - 1
        let group = Self.searched + String(repeating: "x", count: padding) + "\n"
        let groupCount = byteCount / group.utf8.count + 1
        let matchCount = (byteCount - Self.searched.utf8.count) / group.utf8.count + 1
        let written = await Task.detached {
            let text = String(repeating: group, count: groupCount)
            return (try? Data(text.utf8.prefix(byteCount)).write(to: url)) != nil
        }.value
        guard written else { return check(false, "write a file at the text-mode threshold") }

        let stalls = StallGate(smoke: self)
        defer { stalls.close() }
        await measureSmallTabOpening(check, stalls: stalls)
        guard await opensInTextWithinTheFootprint(check, url: url, stalls: stalls) else { return }
        guard let item = app.openFile(url, startingIn: .hex) else {
            return check(false, "the file at the threshold opens in Hex")
        }
        defer { discard(item) }
        window.layoutIfNeeded()
        window.displayIfNeeded()
        await settle()
        // Gated on a tab already drawn in Hex: what this adds is the work that could grow
        // with the file, apart from what any new tab costs.
        await stalls.check("showing a file at the threshold in Text", check) {
            item.setMode(.text)
            await item.finishTextLoad()
            window.layoutIfNeeded()
            item.textView?.display()
        }
        guard item.mode == .text, let textView = item.textView,
            (textView.textStorage?.length ?? 0) > 0
        else { return check(false, "a file at the threshold shows in Text") }
        await replaceAllInLargeText(
            check, item: item, textView: textView, matchCount: matchCount, window: window,
            stalls: stalls)
    }

    /// Opens the file as a user would, which picks Text (D-f), and checks D-a's footprint
    /// budget and the stall limit, then closes the tab.
    private func opensInTextWithinTheFootprint(
        _ check: (Bool, String) -> Void, url: URL, stalls: StallGate
    ) async -> Bool {
        await settle()
        // Pages earlier checks freed but the allocator still holds would hide the growth.
        malloc_zone_pressure_relief(nil, 0)
        let footprintBefore = Self.footprint()
        var opened: EditorItem?
        await stalls.check("opening a tab on a file at the threshold", check) {
            opened = app.openFile(url)
            showNow(opened)
            await opened?.finishTextLoad()
            showNow(opened)
        }
        guard let item = opened else {
            check(false, "the file at the threshold opens")
            return false
        }
        defer { discard(item) }
        let footprintAfter = Self.footprint()
        guard item.mode == .text else {
            check(false, "a file at the threshold opens in Text")
            return false
        }
        if let footprintBefore, let footprintAfter {
            let growth = footprintAfter > footprintBefore ? footprintAfter - footprintBefore : 0
            let megabytes = growth / 1_000_000
            print(
                "  info opening a file at the threshold in Text grew the footprint \(megabytes) MB")
            check(
                growth <= Self.textFootprintBudget,
                "Text at the threshold stays within the footprint budget (\(megabytes) MB)")
        } else {
            check(false, "read the process footprint")
        }
        return true
    }

    /// Lays out and draws the tab's window now, so a gap holds the tab's first draw.
    private func showNow(_ item: EditorItem?) {
        guard let window = item?.viewController.view.window else { return }
        StepTiming.measure("window layout") { window.layoutIfNeeded() }
        StepTiming.measure("window display") { window.displayIfNeeded() }
        StepTiming.measure("text display") { item?.textView?.display() }
    }

    /// What opening a tab costs when the file's size can't matter, in both modes.
    private func measureSmallTabOpening(_ check: (Bool, String) -> Void, stalls: StallGate) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-small-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = String(repeating: "x", count: Self.lineByteCount - 1) + "\n"
        let lineCount = Self.smallFileByteCount / Self.lineByteCount
        guard (try? Data(String(repeating: text, count: lineCount).utf8).write(to: url)) != nil
        else { return check(false, "write a small text file") }

        func openAndDraw(_ mode: EditorMode?) async -> EditorItem? {
            let item = app.openFile(url, startingIn: mode)
            showNow(item)
            await item?.finishTextLoad()
            showNow(item)
            return item
        }

        // The first editor pays for one-time view setup. Report that cost separately
        // so the stall gate measures the work repeated for each new tab.
        var opened: EditorItem?
        await stalls.measure("warming up editor views in Hex") {
            opened = await openAndDraw(.hex)
        }
        guard let warmup = opened else { return check(false, "open the Hex warm-up tab") }
        let warmupID = warmup.id
        opened = nil
        discard(warmup)
        check(
            warmup.mode == .hex && app.controller(containing: warmupID) == nil,
            "open and discard the Hex warm-up tab")
        await settle()

        for mode in [EditorMode.hex, nil] {
            let what = "opening a small file " + (mode == nil ? "in its default mode" : "in Hex")
            await stalls.check(what, check) {
                opened = await openAndDraw(mode)
            }
            guard let item = opened else { return check(false, what) }
            check(item.id != warmupID && item.mode == (mode ?? .text), "\(what) opens a new tab")
            discard(item)
            await settle()
        }
    }

    private func discard(_ item: EditorItem) {
        item.discardChanges()
        item.willClose()
        app.controller(containing: item.id)?.layout.remove(item.id)
    }

    private func replaceAllInLargeText(
        _ check: (Bool, String) -> Void, item: EditorItem, textView: NSTextView, matchCount: Int,
        window: NSWindow, stalls: StallGate
    ) async {
        window.makeFirstResponder(textView)
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled")
        let root = item.viewController.view
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSTextField,
            let replaceAll = app.registry.command(.editorReplaceAll)
        else { return check(false, "the large text tab has a replace row") }
        field.stringValue = Self.searched
        replacement.stringValue = Self.replacement
        guard let findAll = app.registry.command(.editorFindAll) else {
            return check(false, "Find All is available in Text")
        }
        let limit = Searcher.defaultLimit
        await stalls.check("Find All with \(limit) highlights in wrapped text", check) {
            let started = ContinuousClock.now
            check(app.dispatcher.perform(findAll, in: window), "Find All runs on large text")
            let found = await waitUntil { item.textHighlightCount == limit }
            window.layoutIfNeeded()
            textView.display()
            print("  info Find All with \(limit) highlights took \(started.duration(to: .now))")
            check(found, "Find All highlights the first \(limit) matches")
        }
        check(dispatch(.escape, in: window), "Esc clears the highlights")
        check(item.textHighlightCount == 0, "Find All highlights are cleared")
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "Reopen Replace")
        field.stringValue = Self.searched
        replacement.stringValue = Self.replacement
        let lengthBefore = item.length
        let steps = item.session.undoStack.undoCount
        let started = ContinuousClock.now
        await stalls.check("Replace All in a large text file", check) {
            check(app.dispatcher.perform(replaceAll, in: window), "Replace All runs on large text")
            await waitForUndoStep(after: steps, in: item)
            await item.finishTextLoad()
            window.layoutIfNeeded()
            textView.display()
        }
        let elapsed = started.duration(to: .now)
        print("  info Replace All of \(matchCount) matches in text took \(elapsed)")
        let removed = matchCount * (Self.searched.utf8.count - Self.replacement.utf8.count)
        check(
            matchCount > SpanRewrite.matchThreshold
                && item.session.undoStack.undoCount == steps + 1
                && item.length == lengthBefore - UInt64(removed)
                && textView.string.hasPrefix(Self.replacement + "x")
                && (textView.string as NSString).range(of: Self.searched).location == NSNotFound,
            "Replace All in a large text file replaces every match as one undo step")
        check(dispatch(.escape, in: window), "Esc closes the find bar")
        await unwrappedFindAllHighlights(
            check, item: item, textView: textView, field: field, findAll: findAll, window: window,
            stalls: stalls)
    }

    private func unwrappedFindAllHighlights(
        _ check: (Bool, String) -> Void, item: EditorItem, textView: NSTextView,
        field: NSSearchField, findAll: Command, window: NSWindow, stalls: StallGate
    ) async {
        let limit = Searcher.defaultLimit
        field.stringValue = Self.replacement
        item.wrapsLines = false
        window.layoutIfNeeded()
        textView.display()
        await stalls.check("Find All with \(limit) highlights in unwrapped text", check) {
            let started = ContinuousClock.now
            check(app.dispatcher.perform(findAll, in: window), "Find All runs unwrapped")
            let found = await waitUntil { item.textHighlightCount == limit }
            window.layoutIfNeeded()
            textView.display()
            print(
                "  info Find All unwrapped with \(limit) highlights took \(started.duration(to: .now))"
            )
            check(found, "Find All highlights the first \(limit) matches unwrapped")
        }
        window.makeFirstResponder(field)
        await stalls.check("clearing \(limit) highlights in unwrapped text", check) {
            let started = ContinuousClock.now
            check(dispatch(.escape, in: window), "Esc clears the unwrapped highlights")
            window.layoutIfNeeded()
            textView.display()
            print("  info clearing unwrapped highlights took \(started.duration(to: .now))")
            check(item.textHighlightCount == 0, "unwrapped Find All highlights are cleared")
        }
        // Record AppKit's own unwrapped text-edit cost alongside the first keystroke after
        // Find All: with widthTracksTextView off, NSTextView.insertText measures the whole
        // document even with zero highlights.
        check(app.dispatcher.perform(findAll, in: window), "Find All runs before typing")
        let highlightedBeforeTyping = await waitUntil { item.textHighlightCount == limit }
        check(
            highlightedBeforeTyping,
            "Find All highlights the first \(limit) matches before typing")
        window.layoutIfNeeded()
        textView.display()
        window.makeFirstResponder(textView)
        let firstKeyStarted = ContinuousClock.now
        textView.insertText("z", replacementRange: NSRange(location: 0, length: 0))
        window.layoutIfNeeded()
        textView.display()
        print(
            "  info first keystroke after Find All unwrapped took "
                + "\(firstKeyStarted.duration(to: .now))"
        )
        check(item.textHighlightCount == 0, "first keystroke clears unwrapped highlights")
        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)

        window.makeFirstResponder(textView)
        let baselineStarted = ContinuousClock.now
        textView.insertText("q", replacementRange: NSRange(location: 0, length: 0))
        window.layoutIfNeeded()
        textView.display()
        print(
            "  info unwrapped keystroke without highlights took "
                + "\(baselineStarted.duration(to: .now))"
        )
        window.makeFirstResponder(field)
        check(dispatch(.escape, in: window), "Esc closes the find bar")
        item.wrapsLines = true
        window.layoutIfNeeded()
    }

    func hexReplaceAllOverALargeFile(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-large-replace-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let matched = Data("ab".utf8)
        let replaced = Data("XYZ".utf8)
        let page = matched + Data(count: Self.pageByteCount - matched.count)
        let pageCount = Self.hexSampleByteCount / Self.pageByteCount
        let pagesPerChunk = 256
        let written = await Task.detached {
            let chunk = Data((0..<pagesPerChunk).flatMap { _ in page })
            guard (try? Data().write(to: url)) != nil,
                let handle = try? FileHandle(forWritingTo: url)
            else { return false }
            defer { try? handle.close() }
            return (0..<pageCount / pagesPerChunk)
                .allSatisfy { _ in (try? handle.write(contentsOf: chunk)) != nil }
        }.value
        guard written, let item = app.openFile(url),
            let controller = app.controller(containing: item.id)
        else { return check(false, "write and open the large Replace All sample") }
        defer {
            item.discardChanges()
            item.willClose()
            controller.layout.remove(item.id)
        }
        await settle()
        window.makeFirstResponder(item.hexView)
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled")
        let root = item.viewController.view
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSTextField,
            let replaceAll = app.registry.command(.editorReplaceAll)
        else { return check(false, "the large hex tab has a replace row") }
        field.stringValue = String(decoding: matched, as: UTF8.self)
        replacement.stringValue = String(decoding: replaced, as: UTF8.self)
        check(pageCount > SpanRewrite.matchThreshold, "the sample needs a span rewrite")
        let started = ContinuousClock.now
        check(app.dispatcher.perform(replaceAll, in: window), "Replace All runs over 256 MiB")
        await waitForUndoStep(after: 0, in: item)
        print("  info Replace All over 256 MiB in hex took \(started.duration(to: .now))")
        let newPage = replaced + page.dropFirst(matched.count)
        let snapshot = item.snapshot
        let matchesModel = await Task.detached {
            let expected = Data((0..<pagesPerChunk).flatMap { _ in newPage })
            let chunkCount = pageCount / pagesPerChunk
            guard snapshot.length == UInt64(expected.count * chunkCount) else { return false }
            return (0..<chunkCount).allSatisfy { index in
                let start = UInt64(index * expected.count)
                return (try? snapshot.read(start..<start + UInt64(expected.count))) == expected
            }
        }.value
        check(
            item.session.undoStack.undoCount == 1 && matchesModel,
            "Replace All over 256 MiB rewrites every match as one undo step")
        check(dispatch(.escape, in: window), "Esc closes the find bar")
    }

    private func waitForUndoStep(after steps: Int, in item: EditorItem) async {
        let deadline = ContinuousClock.now + Self.replaceDeadline
        while item.session.undoStack.undoCount == steps, ContinuousClock.now < deadline {
            await settle(milliseconds: 10)
        }
    }

    /// The process's `phys_footprint`, what Activity Monitor calls its memory.
    static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}
