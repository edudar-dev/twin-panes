import AppKit
import EditorKit
import TextEditKit
import WorkspaceKit

extension SmokeTest {
    /// The 2 MiB budgets, the live edit just under the limit, and the teardown above it.
    func verifyMarkdownBudgets(_ check: (Bool, String) -> Void, tab: MarkdownSmokeTab) async {
        let host = tab.host
        defer { host.layout.select(tab.item.id) }
        await withMarkdownDocument(check, host: host, bytes: MarkdownSmoke.budgetDocumentBytes) {
            item in
            await verifyTwoMebibyteBudget(check, item: item, host: host)
        }
        let nearLimit = MarkdownSmoke.byteLimit - MarkdownSmoke.nearLimitMargin
        await withMarkdownDocument(check, host: host, bytes: nearLimit) { item in
            await verifyLimitTeardown(check, item: item, host: host)
        }
        let overLimit = MarkdownSmoke.byteLimit + MarkdownSmoke.nearLimitMargin
        await withMarkdownDocument(check, host: host, bytes: overLimit) { item in
            let control =
                Self.view(in: item.viewController.view, id: "editorMarkdownLayout")
                as? NSSegmentedControl
            check(
                control?.toolTip?.contains("3 MiB") == true
                    && (0..<3).allSatisfy { control?.toolTip(forSegment: $0) == control?.toolTip },
                "disabled Markdown layout segments explain the size limit")
            check(
                item.markdownLayout == .source && control?.isEnabled == false
                    && Self.firstSubview(
                        ofType: MarkdownPreviewView.self, in: item.viewController.view) == nil,
                "> 3 MiB Markdown disables layout control without creating WebKit")
        }
    }

    /// Opens, renders and edits a 2 MiB document within the render budget, the main thread
    /// never busy past the stall limit, and the app's own memory growing by less than the memory
    /// budget. Growth is measured from just before the document opens, because the process
    /// footprint at this point of the run also holds everything earlier checks left behind.
    private func verifyTwoMebibyteBudget(
        _ check: (Bool, String) -> Void, item: EditorItem, host: MainWindowController
    ) async {
        let baseline = Self.footprint()
        let gate = StallGate(smoke: self)
        defer { gate.close() }
        await gate.check("opening 2 MiB Markdown in Split", check) {
            item.setMarkdownLayout(.split)
            await item.finishMarkdownPreviewUpdates()
        }
        guard
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: item.viewController.view)
        else { return check(false, "2 MiB Markdown opens a preview in Split") }
        await preview.waitForPageLoad()
        // D78's 1 s is the dev Mac's budget; a slower or shared machine gets a longer one.
        let budgetSeconds = gate.scaled(seconds: MarkdownSmoke.renderBudgetSeconds)
        let openSeconds = preview.lastRenderDurationSeconds
        check(
            openSeconds <= budgetSeconds,
            "2 MiB Markdown renders within \(budgetSeconds) s (\(openSeconds) s)")
        let editSeconds = await liveEdit(
            check, item: item, host: host, preview: preview, gate: gate)
        check(
            editSeconds.map { $0 <= budgetSeconds } ?? false,
            "a live edit in 2 MiB Markdown patches the preview within "
                + "\(budgetSeconds) s (\(editSeconds ?? .nan) s)")

        // The sandbox denies proc_pid_rusage on WebKit's WebContent process (EPERM), so only the
        // app's own memory growth is checked here, against the same budget.
        if let baseline, let bytes = Self.footprint() {
            let growth = bytes > baseline ? bytes - baseline : 0
            check(
                growth <= MarkdownSmoke.footprintBudgetBytes,
                "the app's own memory grows by at most "
                    + "\(MarkdownSmoke.footprintBudgetBytes / MarkdownSmoke.bytesPerMebibyte) MiB "
                    + "(\(growth / MarkdownSmoke.bytesPerMebibyte) MiB)")
        } else {
            check(false, "read the app's memory footprint")
        }
    }

    /// Edits a document just under the limit live, then grows it past the limit and requires
    /// the open preview to be torn down with the layout back on Source.
    private func verifyLimitTeardown(
        _ check: (Bool, String) -> Void, item: EditorItem, host: MainWindowController
    ) async {
        let gate = StallGate(smoke: self)
        defer { gate.close() }
        item.setMarkdownLayout(.split)
        await item.finishMarkdownPreviewUpdates()
        guard
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: item.viewController.view)
        else { return check(false, "Markdown just under 3 MiB opens a preview in Split") }
        await preview.waitForPageLoad()
        // D78 sets the render budget for 2 MiB only; near the limit the edit is held to the
        // stall gate.
        _ = await liveEdit(check, item: item, host: host, preview: preview, gate: gate)

        guard let text = item.textView, host.window?.makeFirstResponder(text) == true else {
            return check(false, "focus the Markdown text view to grow it")
        }
        text.insertText(
            String(repeating: "x", count: MarkdownSmoke.nearLimitMargin * 2),
            replacementRange: NSRange(location: 0, length: 0))
        let tornDown = await waitUntil {
            item.markdownLayout == .source && !preview.isWebViewCreated
        }
        let control =
            Self.view(in: item.viewController.view, id: "editorMarkdownLayout")
            as? NSSegmentedControl
        check(
            tornDown && control?.isEnabled == false,
            "growing an open Split tab past 3 MiB tears the preview down and disables the layouts")
    }

    /// One edit at the top of the document, which must patch the open preview without a stall.
    /// Returns the patch's render time, or nil when the edit never patched the preview; the
    /// caller decides whether a render budget applies to this document size.
    private func liveEdit(
        _ check: (Bool, String) -> Void, item: EditorItem, host: MainWindowController,
        preview: MarkdownPreviewView, gate: StallGate
    ) async -> Double? {
        guard let text = item.textView, host.window?.makeFirstResponder(text) == true else {
            check(false, "focus the Markdown text view to edit it")
            return nil
        }
        let patchesBefore = preview.domPatchCount
        await gate.check("a live edit in a large Markdown document", check) {
            text.insertText("Live ", replacementRange: NSRange(location: 0, length: 0))
            await item.finishMarkdownPreviewUpdates()
        }
        let patched = await waitUntil { preview.domPatchCount > patchesBefore }
        check(patched, "a live edit patches the open preview")
        return patched ? preview.lastRenderDurationSeconds : nil
    }

    /// Runs `body` on a Markdown file of `bytes` bytes opened in `host`, then removes it.
    private func withMarkdownDocument(
        _ check: (Bool, String) -> Void, host: MainWindowController, bytes: Int,
        _ body: (EditorItem) async -> Void
    ) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-md-budget-\(UUID().uuidString).md")
        do {
            try Self.markdownDocument(bytes: bytes).write(to: url)
        } catch {
            return check(false, "write the \(bytes) byte Markdown fixture")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let item = app.openFile(url, in: host) else {
            return check(false, "open the \(bytes) byte Markdown fixture")
        }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        await body(item)
    }

    private static func markdownDocument(bytes: Int) -> Data {
        let paragraph = Data(
            "Benchmark paragraph **bold** `code` line for the size budget.\n\n".utf8)
        var data = Data(capacity: bytes + paragraph.count)
        while data.count < bytes { data.append(paragraph) }
        return data.prefix(bytes)
    }
}
