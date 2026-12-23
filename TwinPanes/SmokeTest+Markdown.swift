import AppKit
import EditorKit
import TextEditKit
import WorkspaceKit

/// The limits the Markdown smoke checks hold the app to, named for what they bound.
enum MarkdownSmoke {
    /// A wait polls this often, up to `pollAttempts` times, before its check reports a timeout.
    static let pollIntervalMilliseconds = 25
    static let pollAttempts = 160
    static let displayPassMilliseconds = 50
    /// A 2 MiB document renders, and takes a live edit, within this many seconds on the dev Mac,
    /// scaled on other machines by the stall gate's machine factor (#13).
    static let renderBudgetSeconds = 1.0
    /// The app's own memory grows by less than this many bytes while a 2 MiB document renders and
    /// takes live edits (#13). WebKit's WebContent process is not readable from the sandbox, so
    /// its share is not part of this budget.
    static let footprintBudgetBytes: UInt64 = 512 * 1024 * 1024
    static let bytesPerMebibyte: UInt64 = 1_048_576
    /// Mirrors `EditorMode.markdownByteLimit`, which EditorKit keeps internal.
    static let byteLimit = 3 * 1024 * 1024
    static let budgetDocumentBytes = 2 * 1024 * 1024
    /// How far under `byteLimit` the near-limit document stays.
    static let nearLimitMargin = 64 * 1024
    static let splitFraction = 0.35
    static let splitFractionTolerance = 0.01
    static let scrollOffset = 180.0
    static let scrollMinimumMove = 50.0
    static let scrollTolerance = 30.0
    static let bottomMargin = 20.0
    /// The scroll-through check's paragraph repeats this phrase often enough to wrap onto
    /// many rows, and is scrolled in this many equal steps.
    static let wrappedPhraseRepeats = 120
    static let wrappedScrollSteps = 6
    static let echoSettleMilliseconds = 300
}

/// The Markdown tab a smoke check drives, with the folders its fixtures live in.
struct MarkdownSmokeTab {
    let item: EditorItem
    let text: NSTextView
    let host: MainWindowController
    let window: NSWindow
    let workDir: URL
    let sub: URL
}

extension SmokeTest {
    func markdownSourceEditing(_ check: (Bool, String) -> Void, folder: URL) async {
        let workDir = folder.appendingPathComponent(
            "smoke-md-\(UUID().uuidString)", isDirectory: true)
        let sub = workDir.appendingPathComponent("sub", isDirectory: true)
        guard
            (try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true))
                != nil
        else { return check(false, "create the Markdown smoke directory") }
        defer { try? FileManager.default.removeItem(at: workDir) }

        let url = sub.appendingPathComponent("Source Sample.md")
        let itemCount = 80
        let numberedList = (1...itemCount).map { "\($0). **Task**\n" }.joined()
        let codeBlock = String(repeating: "let my_long_test_variable_name = 0\n", count: itemCount)
        let source = """
            # Notes

            > A short project update

            Edit **source** and `code`.
            See [the guide](https://example.com) or [sibling](sibling.md) or [target](#section-target).

            - [x] First draft
            - Review edits

            ## Section Target

            Paragraph one with needle for find.

            ![ok](ok.png)
            ![hash](a%23b.png)
            ![remote](https://example.com/pixel.png)
            ![data](data:image/png;base64,AAAA)
            ![vec](vec.svg)
            ![missing](missing.png)
            ![escape](../outside.png)
            ![symlink](symlink.png)
            ![overBytes](overBytes.png)
            ![overPixels](overPixels.png)

            <script>window.__tpXss = 1;</script>
            <div>raw-html-omitted</div>

            """ + "\n" + numberedList + "\n```\n" + codeBlock + "```\n"
        do {
            try Data(source.utf8).write(to: url, options: .withoutOverwriting)
        } catch {
            return check(false, "write the Markdown source fixture")
        }
        guard let item = app.openFile(url),
            let host = app.controller(containing: item.id), let window = host.window
        else { return check(false, "open the Markdown source fixture in the editor") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .text, item.markdownLayout == .source,
            item.isMarkdownHighlightingEnabled,
            let text = item.textView, window.makeFirstResponder(text)
        else {
            return check(false, "Markdown opens in Text mode with Source layout and highlighting")
        }
        guard
            let switcher = Self.view(in: item.viewController.view, id: "editorMode")
                as? NSSegmentedControl,
            switcher.segmentCount == 2,
            switcher.label(forSegment: 0) == "Text",
            switcher.label(forSegment: 1) == "Hex"
        else { return check(false, "the editor switcher is two-way Text | Hex") }
        check(switcher.selectedSegment == 0, "the switcher shows Text selected")
        check(
            await waitUntil { app.markdownWebViewSpare.isReady },
            "a Markdown tab readies a preview web view")
        await markdownColorsReachTheScreen(check, text: text, when: "on open")
        for _ in 0..<100 where !markdownHeadingIsColored(text) {
            await settle(milliseconds: 20)
        }
        check(markdownHeadingIsColored(text), "Markdown draws its source colors")
        let savedAppearance = window.appearance
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            window.layoutIfNeeded()
            check(markdownHeadingIsColored(text), "Markdown draws in \(appearance.rawValue)")
        }
        window.appearance = savedAppearance
        text.insertText("Edited ", replacementRange: NSRange(location: 2, length: 0))
        // Typing draws the text uncolored first, so only a redraw brings the colors back.
        await markdownColorsReachTheScreen(check, text: text, when: "after typing")
        let expected = source.replacingOccurrences(of: "Notes", with: "Edited Notes")
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("h", modifiers: controlCommand, in: window), "switch Text to Hex")
        check(item.mode == .hex && item.canUndo, "Hex keeps the Markdown edit history")
        switcher.selectedSegment = 0
        switcher.sendAction(switcher.action, to: switcher.target)
        check(item.mode == .text, "the editor switcher enters Text from Hex")
        await item.finishTextLoad()
        check(item.mode == .text && text.string == expected, "Markdown keeps the edit")
        check(press("h", modifiers: controlCommand, in: window), "leave Text to Hex")
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T returns to Text")
        await item.finishTextLoad()
        window.layoutIfNeeded()

        let tab = MarkdownSmokeTab(
            item: item, text: text, host: host, window: window, workDir: workDir, sub: sub)
        let restorableState = await markdownPreviewChecks(check, tab: tab)

        do {
            let expectedSaved = Data(text.string.utf8)
            try await item.save()
            await item.finishSaving()
            let saved = try Data(contentsOf: url)
            check(saved == expectedSaved, "Markdown source edits save as bytes")
        } catch {
            check(false, "save Markdown source edits: \(error.localizedDescription)")
        }

        if let restorableState {
            item.willClose()
            host.layout.remove(item.id)
            await verifyMarkdownRestoration(check, saved: restorableState, url: url)
        }
    }

    func structuredTextHighlighting(_ check: (Bool, String) -> Void, folder: URL) async {
        let workDir = folder.appendingPathComponent(
            "smoke-structured-\(UUID().uuidString)", isDirectory: true)
        guard
            (try? FileManager.default.createDirectory(
                at: workDir, withIntermediateDirectories: true)) != nil
        else { return check(false, "create the structured Text smoke directory") }
        defer { try? FileManager.default.removeItem(at: workDir) }

        let yamlURL = workDir.appendingPathComponent("config.yaml")
        let yamlSource = "# Service config\nname: \"twin-panes\"\nport: 8080\nenabled: true\n"
        let jsonURL = workDir.appendingPathComponent("sample.json")
        // Non-canonical spacing verifies saving preserves untouched bytes verbatim.
        let jsonSource = "{\n  \"title\":   \"alpha\",\n  \"untouched\":   [1,  2,  3]\n}\n"
        do {
            try Data(yamlSource.utf8).write(to: yamlURL, options: .withoutOverwriting)
            try Data(jsonSource.utf8).write(to: jsonURL, options: .withoutOverwriting)
        } catch {
            return check(false, "write the YAML and JSON smoke fixtures")
        }

        await verifyStructuredFixture(
            check, url: yamlURL, expectedMode: .structured(.yaml), label: "YAML", edit: nil)
        await verifyStructuredFixture(
            check, url: jsonURL, expectedMode: .structured(.json), label: "JSON",
            edit: (replace: "alpha", with: "beta"))
    }

    private func verifyStructuredFixture(
        _ check: (Bool, String) -> Void, url: URL, expectedMode: SyntaxHighlightMode,
        label: String, edit: (replace: String, with: String)?
    ) async {
        guard let item = app.openFile(url),
            let host = app.controller(containing: item.id), let window = host.window
        else { return check(false, "open the \(label) smoke fixture in the editor") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .text, item.syntaxHighlightMode == expectedMode,
            let text = item.textView, window.makeFirstResponder(text)
        else {
            return check(false, "\(label) opens in Text mode with structured highlighting")
        }
        let colored = await waitUntil { self.markdownHasColorAttributes(text) }
        check(colored, "\(label) computes structured syntax colors in Text mode")
        check(markdownHeadingIsColored(text), "\(label) draws structured syntax colors")

        guard let edit else { return }
        let original = text.string
        let targetRange = (original as NSString).range(of: edit.replace)
        guard targetRange.location != NSNotFound else {
            return check(false, "find target text in \(label) fixture")
        }
        text.insertText(edit.with, replacementRange: targetRange)
        let expected = original.replacingOccurrences(of: edit.replace, with: edit.with)
        do {
            try await item.save()
            await item.finishSaving()
            let saved = try Data(contentsOf: url)
            check(
                saved == Data(expected.utf8),
                "saving edited \(label) preserves untouched bytes verbatim")
        } catch {
            check(false, "save edited \(label): \(error.localizedDescription)")
        }
    }

    /// Runs before any check that draws the text view itself, which would hide stale pixels.
    private func markdownColorsReachTheScreen(
        _ check: (Bool, String) -> Void, text: NSTextView, when moment: String
    ) async {
        #if DEBUG
            let computed = await waitUntil { self.markdownHasColorAttributes(text) }
            check(computed, "Markdown computes its source colors \(moment)")
            // One display pass; nothing else is due that would redraw the text.
            await settle(milliseconds: MarkdownSmoke.displayPassMilliseconds)
            // The heading alone: after an edit, other lines can keep colors drawn earlier.
            check(
                firstLine(of: text).flatMap { showsColorOnScreen(text, in: $0) } == true,
                "Markdown colors reach the screen \(moment)")
        #endif
    }

    private func firstLine(of textView: NSTextView) -> NSRect? {
        guard let layout = textView.textLayoutManager,
            let line = layout.textLayoutFragment(for: layout.documentRange.location)
        else { return nil }
        let origin = textView.textContainerOrigin
        return line.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// Polls `condition` until it holds; false when it never did within the poll limit.
    func waitUntil(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<MarkdownSmoke.pollAttempts {
            if await condition() { return true }
            await settle(milliseconds: MarkdownSmoke.pollIntervalMilliseconds)
        }
        return await condition()
    }

    static func firstSubview<T: NSView>(ofType type: T.Type, in root: NSView) -> T? {
        if let match = root as? T { return match }
        for child in root.subviews {
            if let found = firstSubview(ofType: type, in: child) { return found }
        }
        return nil
    }

    private func markdownHeadingIsColored(_ textView: NSTextView) -> Bool {
        drawsText(textView) && markdownHasColorAttributes(textView)
    }

    private func markdownHasColorAttributes(_ textView: NSTextView) -> Bool {
        guard let layout = textView.textLayoutManager else { return false }
        var isColored = false
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) {
            _, attributes, range in
            isColored =
                attributes[.foregroundColor] != nil
                && range.location.compare(layout.documentRange.location) == .orderedSame
            return false
        }
        return isColored
    }
}
