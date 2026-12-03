import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// The text mode and Replace All at their limits in the running app (docs/plans/M9a.md, D-a,
/// D-l): a file at the size threshold, and a span rewrite over a large file in Hex.
extension SmokeTest {
    /// D-a's memory budget: footprint growth for a UTF-8 file at the threshold.
    private static let textFootprintBudget: UInt64 = 256_000_000
    private static let lineByteCount = 80
    /// One line in this many holds a match: about 6,500 in a file at the threshold, past
    /// `SpanRewrite.matchThreshold`. Far more would make the Debug build's off-main edit
    /// planning (a walk from a byte map checkpoint per match) outlast the smoke test.
    private static let linesPerMatch = 32
    private static let searched = "needle"
    private static let replacement = "pin"
    private static let pageByteCount = 4096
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
        func line(starting word: String) -> String {
            word + String(repeating: "x", count: Self.lineByteCount - word.utf8.count - 1) + "\n"
        }
        let group =
            line(starting: Self.searched)
            + String(repeating: line(starting: ""), count: Self.linesPerMatch - 1)
        let groupCount = byteCount / group.utf8.count + 1
        let matchCount = (byteCount - Self.searched.utf8.count) / group.utf8.count + 1
        let written = await Task.detached {
            let text = String(repeating: group, count: groupCount)
            return (try? Data(text.utf8.prefix(byteCount)).write(to: url)) != nil
        }.value
        guard written else { return check(false, "write a file at the text-mode threshold") }

        let stalls = StallGate(smoke: self)
        defer { stalls.close() }
        await settle()
        // Pages earlier checks freed but the allocator still holds would hide the growth.
        malloc_zone_pressure_relief(nil, 0)
        let footprintBefore = Self.footprint()
        var opened: EditorItem?
        await stalls.check("opening a file at the threshold in Text", check) {
            opened = app.openFile(url)
            await opened?.finishTextLoad()
            window.layoutIfNeeded()
            opened?.textView?.display()
        }
        guard let item = opened else { return check(false, "the file at the threshold opens") }
        defer {
            item.discardChanges()
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        let footprintAfter = Self.footprint()
        guard item.mode == .text, let textView = item.textView else {
            return check(false, "a file at the threshold opens in Text")
        }
        if let footprintBefore, let footprintAfter {
            let growth = footprintAfter > footprintBefore ? footprintAfter - footprintBefore : 0
            let megabytes = growth / 1_000_000
            print("  info opening \(byteCount) bytes in Text grew the footprint \(megabytes) MB")
            check(
                growth <= Self.textFootprintBudget,
                "Text at the threshold stays within the footprint budget (\(megabytes) MB)")
        } else {
            check(false, "read the process footprint")
        }
        await replaceAllInLargeText(
            check, item: item, textView: textView, matchCount: matchCount, window: window,
            stalls: stalls)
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
    private static func footprint() -> UInt64? {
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
