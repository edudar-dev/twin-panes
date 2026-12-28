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
            // A folder, and enough files before those two that the list scrolls.
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent("theme-folder"),
                withIntermediateDirectories: false)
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
            checkFooterStyle(check, theme: theme, in: window)
            checkPaneMarks(check, theme: theme, window: window)
            for (appearance, surface) in [
                (AppAppearance.light, palette.light), (.dark, palette.dark),
            ] {
                app.editorPreferences.settings.appearance = appearance
                window.layoutIfNeeded()
                let start = textView.firstRect(forCharacterRange: selection, actualRange: nil)
                let point = textView.convert(window.convertFromScreen(start).origin, from: nil)
                let fill = drawnColor(
                    of: textView, at: CGPoint(x: point.x + 2, y: point.y - 1))
                check(
                    fill.map(Self.cssColor) == Self.cssColor(surface.unfocusedSelection),
                    "\(theme.displayName) \(appearance.rawValue) inactive source selection drew \(fill.map(Self.cssColor) ?? "nothing")"
                )
                // The editor can regain first responder while Settings still has the key window.
                let moved = window.makeFirstResponder(table) && window.makeFirstResponder(textView)
                let restored = drawnColor(
                    of: textView, at: CGPoint(x: point.x + 2, y: point.y - 1))
                check(
                    moved && !window.isKeyWindow && textView.selectedRange() == selection
                        && restored.map(Self.cssColor) == Self.cssColor(surface.unfocusedSelection),
                    "\(theme.displayName) \(appearance.rawValue) keeps inactive fill after focus returns"
                )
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
                if !drawsSelection(of: table, row: selectedRow, theme: theme, surface: surface) {
                    wrong.append("file list selection")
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
        // The last theme is Indigo, which also marks the panes' roles...
        await paneRolesFlow(
            check, in: controller, browser: browser, editorFile: note, editorText: textView)
        // ...and sets names apart by folder.
        table.scrollRowToVisible(0)
        window.layoutIfNeeded()
        check(
            themes.last?.restylesPanes == true && drawsFolderAccent(in: table, theme: .indigo),
            "Indigo draws folder names in its accent")
        await keycapBar(check, showing: folder)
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

    /// The left panel's footer: its type, and the hairline above it.
    private func checkFooterStyle(
        _ check: (Bool, String) -> Void, theme: AppTheme, in window: NSWindow
    ) {
        guard let panel = window.contentView.flatMap({ Self.view(in: $0, id: "leftPanel") }),
            let line = Self.view(in: panel, id: "statusLine") as? NSTextField,
            let footer = line.superview, let palette = theme.palette
        else { return check(false, "the left panel has a footer") }
        var parted = false
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hairline = (dark ? palette.dark : palette.light).hairline.map(Self.cssColor)
            let top = drawnColor(of: footer, at: CGPoint(x: footer.bounds.midX, y: 0))
            parted = hairline != nil && top.map(Self.cssColor) == hairline
        }
        check(
            line.font?.isFixedPitch == theme.restylesPanes && parted == theme.restylesPanes,
            "\(theme.displayName) sets the footer's type and hairline")
    }

    /// Whether the selected row's leading edge is drawn as `theme` marks a selection: with
    /// its pane's bar under a restyled theme, else in the selection color.
    private func drawsSelection(
        of table: NSTableView, row: Int, theme: AppTheme, surface: ThemeSurfaceColors
    ) -> Bool {
        guard let rowView = table.rowView(atRow: row, makeIfNecessary: true) else { return false }
        let active = rowView.isEmphasized
        let tint = active ? surface.selection : surface.unfocusedSelection
        let bar = active ? surface.accent : surface.secondaryAccent
        let drawn = drawnColor(of: rowView, at: CGPoint(x: 1, y: rowView.bounds.midY))
        return drawn.map(Self.cssColor) == Self.cssColor(theme.restylesPanes ? bar ?? tint : tint)
    }

    /// Whether the folder in row 1 draws `theme`'s second accent.
    private func drawsFolderAccent(in table: NSTableView, theme: AppTheme) -> Bool {
        guard let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true),
            let palette = theme.palette
        else { return false }
        // The last theme check left the app in Dark.
        guard let accent = palette.dark.secondaryAccent.map(Self.cssColor) else { return false }
        // Along the name's middle, a glyph's stem is solid in the text color.
        return stride(from: 24, to: 96, by: 0.5).contains { x in
            stride(from: cell.bounds.midY - 3, to: cell.bounds.midY + 3, by: 0.5).contains { y in
                drawnColor(of: cell, at: CGPoint(x: x, y: y)).map(Self.cssColor) == accent
            }
        }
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
            drawn = text.flatMap { view in
                // Near the bottom trailing corner: clear of a short file's text and of the
                // scrollers.
                let inset: CGFloat = 20
                return drawnColor(
                    of: view,
                    at: CGPoint(x: view.bounds.width - inset, y: view.bounds.height - inset))
            }
            return drawn != nil
        }
        // The last theme check left the app in Dark.
        check(
            drawn.map { Self.cssColor($0) } == Self.cssColor(palette.dark.background),
            "\(theme.displayName) colors Quick View (drew \(drawn.map(Self.cssColor) ?? "nothing"))"
        )
        checkQuickViewTitle(check, theme: theme, quickView: quickView, window: window)
    }

    /// The row names the file only where no pane header does, also after a theme switch.
    private func checkQuickViewTitle(
        _ check: (Bool, String) -> Void, theme: AppTheme, quickView: QuickViewItem,
        window: NSWindow
    ) {
        guard let window = window as? MainWindow,
            let title = Self.view(in: quickView.viewController.view, id: "quickViewTitle")
        else { return check(false, "Quick View has a title") }
        check(
            title.isHidden == theme.restylesPanes,
            "\(theme.displayName) names the file once above Quick View")
        guard theme.restylesPanes else { return }
        window.theme = .system
        window.layoutIfNeeded()
        check(!title.isHidden, "Leaving \(theme.displayName) brings back the Quick View title")
        window.theme = theme
        window.layoutIfNeeded()
        check(title.isHidden, "Returning to \(theme.displayName) drops the Quick View title")
    }

    /// The color `view` draws at `point`, in points from its top leading corner.
    func drawnColor(of view: NSView, at point: CGPoint) -> EditorRGBColor? {
        // Drawn into sRGB, so that reading it back converts nothing.
        guard
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)?
                .retagging(with: .sRGB),
            view.bounds.contains(point)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Not `colorAt`, which reports the bitmap's values as generic RGB.
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let spot = CGRect(
            x: (point.x * scale).rounded(.down), y: (point.y * scale).rounded(.down),
            width: 1, height: 1)
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
            let image = bitmap.cgImage?.cropping(to: spot),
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
    static func cssColor(_ color: EditorRGBColor) -> String {
        let channels = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        return "rgb(\(channels.map(String.init).joined(separator: ", ")))"
    }
}
