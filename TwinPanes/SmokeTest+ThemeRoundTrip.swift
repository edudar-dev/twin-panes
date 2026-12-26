import AppKit
import BrowserKit
import EditorKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

/// One part of the window taken to Indigo and back while it shows.
private struct RoundTripSurface {
    let name: String
    let show: @MainActor () -> Void
    let view: @MainActor () -> NSView?
    /// Everything a theme switch must leave alone: scroll position, selection, edits.
    let place: @MainActor () async -> String
}

extension SmokeTest {
    private static let settlingScroll: CGFloat = 40
    /// Wide enough for the browser's columns, and leaves the Markdown Split its width.
    private static let roundTripLeftWidth: CGFloat = 400

    /// From System to Indigo and back in both appearances, on a browser, a Hex and a
    /// Markdown editor with unsaved edits, Quick View and the function-key bar: each keeps
    /// its place, and ends up drawn exactly as before Indigo (#233).
    func themeRoundTripFlow(_ check: (Bool, String) -> Void) async {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-round-trip-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("bytes.bin")
        let note = folder.appendingPathComponent("note.md")
        let data = folder.appendingPathComponent("list.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data((0..<65_536).map { UInt8($0 % 256) }).write(to: binary)
            let sections = String(repeating: "## Heading\n\nBody with `code`.\n\n", count: 50)
            try Data(sections.utf8).write(to: note)
            let numbers = (0..<500).map(String.init).joined(separator: ",")
            try Data("{\"numbers\":[\(numbers)]}".utf8).write(to: data)
            for index in 100..<160 {
                try Data().write(to: folder.appendingPathComponent("a-\(index).txt"))
            }
        } catch {
            return check(false, "create theme round-trip fixtures: \(error)")
        }

        let controller = app.openMainWindow()
        defer {
            app.editorPreferences.resetToDefaults()
            NSApp.appearance = nil
            controller.closeWithoutAsking()
        }
        guard let window = controller.window,
            let browser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "a new window has a browser for the theme round trip") }
        // Room enough that nothing the right panel shows pushes a divider, so a view is as
        // wide when it is looked at again: no sidebar, and a narrower left panel.
        let sidebarShown = controller.frameController.isSidebarShown
        if sidebarShown { controller.frameController.toggleSidebarShown(nil) }
        defer { if sidebarShown { controller.frameController.toggleSidebarShown(nil) } }
        setPanelDivider(in: window) { _ in Self.roundTripLeftWidth }
        browser.go(to: folder)
        await browser.listed()

        guard let hex = app.openFile(binary, in: controller, slot: .rightPanel),
            let editor = app.openFile(note, in: controller, slot: .rightPanel)
        else { return check(false, "open the theme round-trip files") }
        defer {
            for item in [hex, editor] {
                item.discardChanges()
                item.willClose()
                controller.layout.remove(item.id)
            }
        }
        await editor.finishTextLoad()
        editor.setMarkdownLayout(.split)
        await editor.finishMarkdownPreviewUpdates()
        guard let textView = editor.textView,
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: editor.viewController.view)
        else { return check(false, "the theme round-trip note is in Markdown Split") }
        await preview.waitForPageLoad()

        controller.layout.select(hex.id)
        window.layoutIfNeeded()
        window.makeFirstResponder(hex.hexView)
        hex.hexView.go(to: 0x3e80)
        type("AB", in: window)
        hex.hexView.select(0x3e80..<0x3ea0)
        hex.hexView.scroll(toTopRow: 0x3e0)

        controller.layout.select(editor.id)
        window.layoutIfNeeded()
        let middle = textView.string.utf16.count / 2
        textView.insertText("edited ", replacementRange: NSRange(location: middle, length: 0))
        textView.setSelectedRange(NSRange(location: middle, length: 6))
        textView.scrollRangeToVisible(textView.selectedRange())
        await editor.finishMarkdownPreviewUpdates()
        // Right after a jump the preview can sit a line off the source; a scroll, as the
        // user's, settles it, so that a later move is the theme's doing.
        await settle()
        textView.scroll(NSPoint(x: 0, y: textView.visibleRect.minY - Self.settlingScroll))
        await editor.finishMarkdownPreviewUpdates()

        // F3 on the JSON file, then a page down.
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        guard let row = browser.entries.firstIndex(where: { $0.name == data.lastPathComponent })
        else { return check(false, "the theme round-trip JSON is listed") }
        table.selectRowIndexes([row + 1], byExtendingSelection: false)
        table.scrollRowToVisible(row + 1)
        guard dispatch(.function(3), in: window),
            let quickView = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        else { return check(false, "F3 opens Quick View for the theme round trip") }
        defer {
            quickView.willClose()
            controller.layout.remove(quickView.id)
        }
        let structured = { @MainActor in
            Self.view(in: quickView.viewController.view, id: "structuredPreviewTextView")
        }
        // By its scrollers: the drawing also changes as the content arrives.
        let scrolled = { @MainActor in
            structured()?.subviews.compactMap { ($0 as? NSScroller)?.doubleValue }.max() ?? 0
        }
        let paged = await waitUntil {
            if scrolled() > 0 { return true }
            _ = structured()?.tryToPerform(#selector(NSResponder.pageDown(_:)), with: nil)
            return false
        }
        check(paged, "Quick View scrolls before the theme round trip")

        NSApp.sendAction(Selector(("toggleFunctionKeys:")), to: nil, from: nil)
        defer { NSApp.sendAction(Selector(("toggleFunctionKeys:")), to: nil, from: nil) }

        func panel(_ slot: SlotID) -> @MainActor () -> NSView? {
            { window.contentView.flatMap { Self.view(in: $0, id: slot.rawValue) } }
        }
        let surfaces = [
            RoundTripSurface(
                name: "the browser",
                show: {
                    controller.layout.select(browser.id)
                    window.makeFirstResponder(table)
                },
                view: panel(.leftPanel),
                place: { "\(table.selectedRowIndexes.map { $0 }) \(table.visibleRect.origin)" }),
            RoundTripSurface(
                name: "Hex",
                show: {
                    controller.layout.select(hex.id)
                    window.makeFirstResponder(hex.hexView)
                },
                view: panel(.rightPanel),
                place: {
                    "row \(hex.hexView.topRow), \(hex.hexView.selection.range), "
                        + "dirty \(hex.isDirty), undo \(hex.canUndo)"
                }),
            RoundTripSurface(
                name: "Text and Markdown preview",
                show: {
                    controller.layout.select(editor.id)
                    window.makeFirstResponder(textView)
                },
                // The preview draws from another process, so its pixels can't be
                // compared here; its colors are read from the page below.
                view: { textView.enclosingScrollView },
                place: {
                    let top = textView.characterIndexForInsertion(at: textView.visibleRect.origin)
                    let scrolled =
                        await preview.evaluatePreviewScript("return window.scrollY") as? Double
                    return "character \(top), \(textView.selectedRange()), "
                        + "\(textView.string.utf16.count) long, dirty \(editor.isDirty), "
                        + "undo \(editor.canUndo), preview at \(scrolled ?? -1)"
                }),
            RoundTripSurface(
                name: "Quick View",
                show: { controller.layout.select(quickView.id) },
                view: panel(.rightPanel),
                // Coarse, as Indigo's role stripe leaves it a little less height; the
                // drawing shows the exact position.
                place: {
                    let scrollers = structured()?.subviews.compactMap { $0 as? NSScroller }
                    let scrolled = scrollers?.map { String(format: "%.2f", $0.doubleValue) }
                    return "\(quickView.title), scrolled \(scrolled ?? [])"
                }),
            RoundTripSurface(
                name: "the function-key bar",
                show: {
                    controller.layout.select(browser.id)
                    window.makeFirstResponder(table)
                },
                view: { controller.frameController.functionKeyBar }, place: { "" }),
        ]
        let tabs = controller.layout.allItems.map(\.id)
        let appearances = [AppAppearance.light, .dark]
        let previewColor = { @MainActor () async -> String? in
            await preview.evaluatePreviewScript(
                "return getComputedStyle(document.body).backgroundColor") as? String
        }
        // All recorded before the first switch, so that what a view loses while hidden
        // shows too.
        var previewColors: [AppAppearance: String] = [:]
        var recorded: [AppAppearance: [(drawing: Data?, place: String)]] = [:]
        // Twice, keeping the second: icons arrive late, per appearance, on a cold machine.
        for appearance in appearances + appearances {
            app.editorPreferences.settings.appearance = appearance
            recorded[appearance] = []
            for surface in surfaces {
                show(surface, in: window)
                _ = await waitUntil { browser.shownIconsAreCurrent }
                let drawn = await settledDrawing(of: surface.view)
                recorded[appearance, default: []].append((drawn, await surface.place()))
            }
            previewColors[appearance] = await previewColor()
        }
        for appearance in appearances {
            app.editorPreferences.settings.appearance = appearance
            for (surface, system) in zip(surfaces, recorded[appearance] ?? []) {
                show(surface, in: window)
                await roundTrip(check, surface, from: system, appearance: appearance, in: window)
            }
            controller.layout.select(quickView.id)
            app.editorPreferences.settings.theme = .indigo
            window.layoutIfNeeded()
            let palette = ThemePalette.indigo
            let expected = appearance == .light ? palette.light : palette.dark
            let background = await settledDrawnBackground(of: structured)
            check(
                background.map(Self.cssColor) == Self.cssColor(expected.background),
                "Indigo \(appearance.rawValue) colors Quick View")
            app.editorPreferences.settings.theme = .system

            controller.layout.select(editor.id)
            app.editorPreferences.settings.theme = .indigo
            let indigo = await waitUntil {
                await previewColor() == Self.cssColor(expected.background)
            }
            app.editorPreferences.settings.theme = .system
            let back = await waitUntil { await previewColor() == previewColors[appearance] }
            check(
                indigo && back,
                "Indigo \(appearance.rawValue) colors the Markdown preview, System takes it back")
        }
        check(
            controller.layout.allItems.map(\.id) == tabs,
            "Indigo and back keeps the open tabs")

        let undo = #selector(HexEditorActions.undo(_:))
        controller.layout.select(hex.id)
        window.makeFirstResponder(hex.hexView)
        check(
            menu(undo, key: "z", in: window) && !hex.isDirty,
            "the Hex edit can still be undone after Indigo and back")
        controller.layout.select(editor.id)
        window.layoutIfNeeded()
        window.makeFirstResponder(textView)
        await sendEditMenu(undo, in: window, item: editor)
        let undone = await waitUntil { !textView.string.contains("edited ") }
        check(
            undone && !editor.isDirty,
            "the Text edit can still be undone after Indigo and back "
                + "(focused \(window.firstResponder === textView), dirty \(editor.isDirty))")
    }

    private func show(_ surface: RoundTripSurface, in window: NSWindow) {
        surface.show()
        window.layoutIfNeeded()
        // Without events nothing updates the window, and the function-key bar lags focus.
        window.update()
    }

    private func roundTrip(
        _ check: (Bool, String) -> Void, _ surface: RoundTripSurface,
        from system: (drawing: Data?, place: String), appearance: AppAppearance,
        in window: NSWindow
    ) async {
        app.editorPreferences.settings.theme = .indigo
        window.layoutIfNeeded()
        let restyled = await waitUntil { drawing(of: surface.view()) != system.drawing }
        let underIndigo = await surface.place()

        app.editorPreferences.settings.theme = .system
        window.layoutIfNeeded()
        let reverted = await waitUntil { drawing(of: surface.view()) == system.drawing }
        let after = await surface.place()
        let differs =
            reverted ? "" : " at \(differingArea(system.drawing, drawing(of: surface.view())))"

        check(
            restyled && reverted && underIndigo == system.place && after == system.place,
            "\(appearance.rawValue): \(surface.name) keeps its place to Indigo and back "
                + "(restyled \(restyled), reverted \(reverted)\(differs), "
                + "\(system.place) | \(underIndigo) | \(after))")
    }

    private func drawing(of view: NSView?) -> Data? {
        guard let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    /// The pixels in which two drawings differ, to tell a late icon from a style left on.
    private func differingArea(_ before: Data?, _ after: Data?) -> String {
        guard let old = before.flatMap(NSBitmapImageRep.init(data:)),
            let new = after.flatMap(NSBitmapImageRep.init(data:)), old.size == new.size
        else { return "another size" }
        var area = CGRect.null
        for y in 0..<old.pixelsHigh {
            for x in 0..<old.pixelsWide where old.colorAt(x: x, y: y) != new.colorAt(x: x, y: y) {
                area = area.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return "\(area) of \(old.pixelsWide)x\(old.pixelsHigh)"
    }

    /// What `view` draws once two looks agree, past background loading and shaping.
    private func settledDrawing(of view: @MainActor () -> NSView?) async -> Data? {
        var last: Data?
        _ = await waitUntil {
            await settle()
            let next = drawing(of: view())
            defer { last = next }
            return next != nil && next == last
        }
        return last
    }

    /// The color near `view`'s bottom trailing corner, clear of its text and scrollers.
    private func settledDrawnBackground(
        of view: @MainActor () -> NSView?
    ) async -> EditorRGBColor? {
        _ = await settledDrawing(of: view)
        let inset: CGFloat = 20
        return view().flatMap {
            drawnColor(
                of: $0, at: CGPoint(x: $0.bounds.width - inset, y: $0.bounds.height - inset))
        }
    }
}
