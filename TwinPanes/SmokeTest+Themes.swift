import AppKit
import BrowserKit
import EditorKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// The low-color themes in both appearances on real files, chosen in Settings: browser,
    /// window chrome, Text, Hex, Quick View and Markdown preview, keeping the open file's
    /// edits, undo history, selection and scroll position.
    func calmThemesFlow(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    ) async {
        let themes: [AppTheme] = [.paper, .graphite, .harbor, .ledger, .lichen, .kiln, .indigo]
        guard let window = controller.window,
            let browser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "window has a browser for the theme checks") }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-themes-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appendingPathComponent("theme-note.md")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sections = String(repeating: "## Heading\n\nBody with `code`.\n\n", count: 50)
            try Data(sections.utf8).write(to: note)
            try Data(#"{"name":"twin","ok":true}"#.utf8)
                .write(to: folder.appendingPathComponent("theme.json"))
            // Enough files before those two that the list scrolls.
            for index in 100..<160 {
                try Data().write(to: folder.appendingPathComponent("a-\(index).txt"))
            }
        } catch {
            return check(false, "create theme smoke fixtures: \(error)")
        }
        let savedFolder = browser.folder
        defer { browser.go(to: savedFolder) }
        browser.go(to: folder)
        await browser.listed()
        guard let editor = app.openFile(note, in: controller, slot: .rightPanel) else {
            return check(false, "open the theme smoke note")
        }
        defer {
            editor.willClose()
            controller.layout.remove(editor.id)
            app.editorPreferences.resetToDefaults()
            NSApp.appearance = nil
            app.settingsWindow?.window?.close()
        }
        await editor.finishTextLoad()
        editor.setMarkdownLayout(.split)
        await editor.finishMarkdownPreviewUpdates()
        app.showSettings(nil)
        guard let textView = editor.textView,
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: editor.viewController.view),
            let popUp = app.settingsWindow?.themePopUp
        else { return check(false, "theme smoke note is open in Markdown Split with Settings") }
        await preview.waitForPageLoad()

        let middle = textView.string.utf16.count / 2
        textView.insertText("edited ", replacementRange: NSRange(location: middle, length: 0))
        textView.setSelectedRange(NSRange(location: middle, length: 6))
        textView.scrollRangeToVisible(textView.selectedRange())
        window.makeFirstResponder(textView)
        await editor.finishMarkdownPreviewUpdates()
        let text = textView.string
        let selection = textView.selectedRange()
        // By character: TextKit 2 revises its height estimate, and so the offset, on restyling.
        func topCharacter() -> Int {
            textView.characterIndexForInsertion(at: textView.visibleRect.origin)
        }
        let top = topCharacter()
        guard let listed = browser.entries.firstIndex(where: { $0.name == "theme.json" }) else {
            return check(false, "theme fixtures are listed")
        }
        let selectedRow = listed + 1  // past ".."
        table.selectRowIndexes([selectedRow], byExtendingSelection: false)
        table.scrollRowToVisible(selectedRow)

        for theme in themes {
            let index = popUp.itemArray.firstIndex {
                ($0.representedObject as? String) == theme.rawValue
            }
            guard let palette = theme.palette, let index else {
                check(false, "Settings offers the \(theme.displayName) theme")
                continue
            }
            let listPosition = (table.selectedRowIndexes, table.visibleRect.origin)
            popUp.selectItem(at: index)
            popUp.sendAction(popUp.action, to: popUp.target)
            window.layoutIfNeeded()
            check(
                listPosition.1.y > 0
                    && (table.selectedRowIndexes, table.visibleRect.origin) == listPosition,
                "\(theme.displayName) keeps the file list's selection and scroll position")
            checkFileListStyle(check, theme: theme, table: table)
            for (appearance, surface) in [
                (AppAppearance.light, palette.light), (.dark, palette.dark),
            ] {
                app.editorPreferences.settings.appearance = appearance
                window.layoutIfNeeded()
                var wrong: [String] = []
                window.effectiveAppearance.performAsCurrentDrawingAppearance {
                    let hex = editor.hexView.colors
                    let shown: [(String, NSColor, EditorRGBColor)] = [
                        ("browser", table.backgroundColor, surface.background),
                        ("window", window.backgroundColor, surface.gutterBackground),
                        ("text background", textView.backgroundColor, surface.background),
                        ("Hex text", hex.hexText, surface.text),
                        ("Hex background", hex.background, surface.background),
                        ("Hex selection", hex.selection, surface.selection),
                        ("syntax key", hex.syntaxColor(for: .key), surface.syntax.key),
                    ]
                    wrong = shown.filter { EditorAppearance.rgbColor(from: $0.1) != $0.2 }
                        .map(\.0)
                }
                check(
                    wrong.isEmpty,
                    "\(theme.displayName) \(appearance.rawValue) colors browser, window, Text and Hex (wrong: \(wrong))"
                )
                let expected = "\(theme.rawValue) \(Self.cssColor(surface.background))"
                let previewed = await waitUntil {
                    await preview.evaluatePreviewScript(
                        "return document.documentElement.dataset.tpTheme + ' ' + "
                            + "getComputedStyle(document.body).backgroundColor;") as? String
                        == expected
                }
                check(
                    previewed,
                    "\(theme.displayName) \(appearance.rawValue) colors the Markdown preview")
            }
            check(
                app.editorPreferences.settings.theme == theme
                    && EditorPreferences(defaults: app.preferences).settings.theme == theme,
                "\(theme.displayName) persists in UserDefaults")
            let changed = [
                ("edits", editor.isDirty && textView.string == text),
                ("undo", editor.canUndo),
                ("selection", textView.selectedRange() == selection),
                ("scroll position", top > 0 && topCharacter() == top),
                ("focus", window.firstResponder === textView),
            ].filter { !$0.1 }.map(\.0)
            check(
                changed.isEmpty,
                "\(theme.displayName) keeps the open file as it was (changed: \(changed))")
            await themedQuickView(
                check, theme: theme, browser: browser, table: table, controller: controller)
            controller.layout.select(editor.id)
            window.makeFirstResponder(textView)
        }
    }

    /// The column labels, and the font of "..", the one row with a text field of its own.
    private func checkFileListStyle(
        _ check: (Bool, String) -> Void, theme: AppTheme, table: NSTableView
    ) {
        let titles = ["Name", "Size", "Date Modified", "Kind"]
        let parent = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView
        check(
            table.tableColumns.map(\.headerCell.stringValue)
                == (theme.restylesPanes ? titles.map { $0.uppercased() } : titles)
                && parent?.textField?.font?.isFixedPitch == theme.restylesPanes,
            "\(theme.displayName) sets the file list's type and column labels")
    }

    /// F3 on a JSON file, read back from what the Quick View draws.
    private func themedQuickView(
        _ check: (Bool, String) -> Void, theme: AppTheme, browser: BrowserItem,
        table: NSTableView, controller: MainWindowController
    ) async {
        guard let window = controller.window, let palette = theme.palette,
            let row = browser.entries.firstIndex(where: { $0.name == "theme.json" })
        else { return check(false, "theme Quick View fixture is listed") }
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        table.selectRowIndexes([row + 1], byExtendingSelection: false)
        guard dispatch(.function(3), in: window),
            let quickView = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        else { return check(false, "F3 opens Quick View under \(theme.displayName)") }
        defer {
            quickView.willClose()
            controller.layout.remove(quickView.id)
        }
        var drawn: EditorRGBColor?
        _ = await waitUntil {
            window.layoutIfNeeded()
            let text = Self.view(
                in: quickView.viewController.view, id: "structuredPreviewTextView")
            drawn = text.flatMap(drawnBackground(of:))
            return drawn != nil
        }
        // The last theme check left the app in Dark.
        check(
            drawn.map { Self.cssColor($0) } == Self.cssColor(palette.dark.background),
            "\(theme.displayName) colors Quick View (drew \(drawn.map(Self.cssColor) ?? "nothing"))"
        )
    }

    /// The color `view` draws near its bottom trailing corner, clear of a short file's text
    /// and of the scrollers.
    private func drawnBackground(of view: NSView) -> EditorRGBColor? {
        let inset = 40
        // Drawn into sRGB, so that reading it back converts nothing.
        guard
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)?
                .retagging(with: .sRGB),
            bitmap.pixelsWide > inset, bitmap.pixelsHigh > inset
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Not `colorAt`, which reports the bitmap's values as generic RGB.
        let corner = CGRect(
            x: bitmap.pixelsWide - inset, y: bitmap.pixelsHigh - inset, width: 1, height: 1)
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
            let image = bitmap.cgImage?.cropping(to: corner),
            let context = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return EditorRGBColor(
            red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
            blue: Double(pixel[2]) / 255)
    }

    /// `color` as CSS computes it, which also compares colors at 8 bits a channel.
    private static func cssColor(_ color: EditorRGBColor) -> String {
        let channels = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        return "rgb(\(channels.map(String.init).joined(separator: ", ")))"
    }
}
