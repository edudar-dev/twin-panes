import AppKit
import BrowserKit
import Darwin
import EditorKit
import HexViewKit
import QuickLookUI
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// M7 integration checks (D57, D59, D60, docs/spec/browser.md#preview-pane-and-quick-view): collapsible preview pane, Quick Look vs hex
    /// auto-selection, pinning, F3 / ⇧F3 Quick View, active-panel F4, live dirty-session sync,
    /// and a 1,000-file cursor sweep creating zero EditorSessions under the stall gate.
    func previewAndQuickView(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    )
        async
    {
        guard let window = controller.window,
            let leftBrowser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let rightBrowser = controller.layout.selectedItem(in: .rightPanel) as? BrowserItem,
            let leftTable = leftBrowser.preferredFirstResponder as? NSTableView,
            let rightTable = rightBrowser.preferredFirstResponder as? NSTableView,
            let preview = controller.frameController.previewPane as? PreviewPaneViewController
        else { return check(false, "window has both browsers and a preview pane") }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-preview-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        guard makePreviewFixtures(in: tempRoot) else {
            return check(false, "create preview smoke fixtures")
        }

        let savedLeft = leftBrowser.folder
        let savedRight = rightBrowser.folder
        defer {
            if controller.frameController.isPreviewPaneShown {
                _ = dispatch(KeyChord("p", [.command, .shift]), in: window)
            }
            for item in controller.layout.allItems
            where item is QuickViewItem || item is EditorItem {
                item.willClose()
                controller.layout.remove(item.id)
            }
            controller.layout.select(leftBrowser.id)
            leftBrowser.go(to: savedLeft)
            rightBrowser.go(to: savedRight)
        }

        leftBrowser.go(to: tempRoot)
        await leftBrowser.listed()
        rightBrowser.go(to: tempRoot)
        await rightBrowser.listed()
        controller.layout.select(leftBrowser.id)
        window.makeFirstResponder(leftTable)

        await previewPaneChecks(
            check, browser: leftBrowser, table: leftTable, preview: preview,
            controller: controller, window: window)
        await quickViewChecks(
            check, browser: leftBrowser, table: leftTable, controller: controller, window: window)
        await structuredQuickViewChecks(
            check, browser: leftBrowser, table: leftTable, controller: controller, window: window)
        await activePanelAndDirtySyncChecks(
            check, leftBrowser: leftBrowser, leftTable: leftTable, rightBrowser: rightBrowser,
            rightTable: rightTable, controller: controller, window: window)
        check(app.sessions.sessions.isEmpty, "closing editor leaves zero active EditorSessions")
        await cursorSweepCheck(
            check, browser: leftBrowser, table: leftTable, preview: preview,
            controller: controller, window: window)

        await leftBrowser.listed()
        await rightBrowser.listed()
    }

    private func previewPaneChecks(
        _ check: (Bool, String) -> Void, browser: BrowserItem, table: NSTableView,
        preview: PreviewPaneViewController, controller: MainWindowController, window: NSWindow
    ) async {
        // Earlier checks leave the divider anywhere; both panels must fit beside the preview.
        setPanelDivider(in: window) { $0 / 2 }
        let initialFraction = controller.frameController.windowState.dividerFraction
        check(
            dispatch(KeyChord("p", [.command, .shift]), in: window), "⇧⌘P opens the preview pane")
        window.layoutIfNeeded()
        let shownFraction = controller.frameController.windowState.dividerFraction
        let metadataHeight = Self.view(in: preview.view, id: "previewMetadata")?.frame.height ?? 0
        check(
            controller.frameController.isPreviewPaneShown
                && controller.frameController.windowState.previewShown == true
                && preview.view.frame.width >= 200
                && metadataHeight >= 120,
            "preview pane is shown with real layout (\(Int(preview.view.frame.width)) pt wide, metadata \(Int(metadataHeight)) pt tall)"
        )
        panelSlotChecks(check, preview: preview, controller: controller, window: window)

        select(name: "hello.txt", in: browser, table: table)
        await waitFor {
            Self.allText(in: preview.view, underID: "previewMetadata")
                .contains("com.twinpanes.smoke")
        }
        check(
            Self.allText(in: preview.view, underID: "previewMetadata")
                .contains("com.twinpanes.smoke"),
            "preview pane shows Quick Look and xattr metadata for hello.txt")

        check(
            dispatch(KeyChord("p", [.command, .shift]), in: window), "⇧⌘P hides the preview pane")
        window.layoutIfNeeded()
        let hiddenFraction = controller.frameController.windowState.dividerFraction
        check(
            !controller.frameController.isPreviewPaneShown
                && controller.frameController.windowState.previewShown == false,
            "preview pane is collapsed and recorded in WindowState")
        if let initialFraction, let shownFraction, let hiddenFraction {
            check(
                abs(shownFraction - initialFraction) <= 0.01
                    && abs(hiddenFraction - initialFraction) <= 0.01,
                "⇧⌘P preserves panel split ratio (\(String(format: "%.3f -> %.3f -> %.3f", initialFraction, shownFraction, hiddenFraction)))"
            )
        } else {
            check(false, "dividerFraction is available before and after ⇧⌘P")
        }
        pushedDividerCheck(check, controller: controller, window: window)
    }

    private func pushedDividerCheck(
        _ check: (Bool, String) -> Void, controller: MainWindowController, window: NSWindow
    ) {
        let rightWidth: CGFloat = 250
        setPanelDivider(in: window) { $0 - rightWidth }
        func toggledFraction() -> Double {
            _ = dispatch(KeyChord("p", [.command, .shift]), in: window)
            window.layoutIfNeeded()
            return controller.frameController.windowState.dividerFraction ?? .nan
        }
        let before = controller.frameController.windowState.dividerFraction ?? .nan
        let beside = toggledFraction()
        let after = toggledFraction()
        check(
            before - beside > 0.01 && abs(after - before) <= 0.01,
            "hiding the preview brings back a divider it pushed (\(String(format: "%.3f -> %.3f -> %.3f", before, beside, after)))"
        )
        setPanelDivider(in: window) { $0 / 2 }
    }

    /// Puts the panel divider where `leftWidth` says, given the width the panels share.
    func setPanelDivider(in window: NSWindow, leftWidth: (CGFloat) -> CGFloat) {
        window.layoutIfNeeded()
        guard let content = window.contentView,
            let left = Self.view(in: content, id: SlotID.leftPanel.rawValue),
            let split = left.superview as? NSSplitView
        else { return }
        split.setPosition(
            round(leftWidth(split.bounds.width - split.dividerThickness)), ofDividerAt: 0)
        window.layoutIfNeeded()
    }

    private func panelSlotChecks(
        _ check: (Bool, String) -> Void, preview: PreviewPaneViewController,
        controller: MainWindowController, window: NSWindow
    ) {
        guard let content = window.contentView else {
            return check(false, "window has contentView for panelSlot(at:) checks")
        }
        func windowCenter(of view: NSView) -> NSPoint {
            view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        let leftView = Self.view(in: content, id: SlotID.leftPanel.rawValue)
        let rightView = Self.view(in: content, id: SlotID.rightPanel.rawValue)
        check(
            leftView.map {
                controller.frameController.panelSlot(at: windowCenter(of: $0)) == .leftPanel
            } ?? false,
            "panelSlot(at:) routes left panel point to .leftPanel")
        check(
            rightView.map {
                controller.frameController.panelSlot(at: windowCenter(of: $0)) == .rightPanel
            } ?? false,
            "panelSlot(at:) routes right panel point to .rightPanel")
        check(
            controller.frameController.panelSlot(at: windowCenter(of: preview.view)) == nil,
            "panelSlot(at:) returns nil over the preview pane")
        if controller.frameController.isSidebarShown,
            let sidebarView = Self.view(in: content, id: "sidebar")
        {
            check(
                controller.frameController.panelSlot(at: windowCenter(of: sidebarView)) == nil,
                "panelSlot(at:) returns nil over the sidebar")
        }
    }

    private func quickViewChecks(
        _ check: (Bool, String) -> Void, browser: BrowserItem, table: NSTableView,
        controller: MainWindowController, window: NSWindow
    ) async {
        select(name: "hello.txt", in: browser, table: table)
        await editOpensTextFileInText(check, in: controller, window: window)
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        check(dispatch(.function(3), in: window), "F3 opens Quick View")
        let qv = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        check(
            qv?.currentURL?.lastPathComponent == "hello.txt"
                && qv?.activeMode == .text
                && controller.layout.activePanel == .leftPanel
                && window.firstResponder === table,
            "F3 opens Quick View in Text mode in opposite panel without stealing focus")

        if let qv, let responder = qv.preferredFirstResponder {
            let controlCommand: NSEvent.ModifierFlags = [.control, .command]
            window.makeFirstResponder(responder)
            check(
                press("h", modifiers: controlCommand, in: window) && qv.activeMode == .hex,
                "⌃⌘H switches Quick View to Hex")
            check(
                press("t", modifiers: controlCommand, in: window) && qv.activeMode == .text,
                "⌃⌘T switches Quick View to Text")
            window.makeFirstResponder(table)
        }

        select(name: "raw.bin", in: browser, table: table)
        await waitFor { qv?.currentURL?.lastPathComponent == "raw.bin" && qv?.activeMode == .hex }
        check(
            qv?.currentURL?.lastPathComponent == "raw.bin" && qv?.activeMode == .hex,
            "moving cursor retargets following Quick View and switches to hex")

        if let qv,
            let keepButton = Self.view(in: qv.viewController.view, id: "quickViewPinButton")
                as? NSButton
        {
            keepButton.performClick(nil)
            check(
                keepButton.imagePosition == .imageOnly && keepButton.state == .on && qv.isPinned,
                "Keep toggle freezes Quick View")
            select(name: "hello.txt", in: browser, table: table)
            await settle(milliseconds: 50)
            check(
                qv.currentURL?.lastPathComponent == "raw.bin",
                "kept Quick View ignores selection changes")
            keepButton.performClick(nil)
            check(keepButton.state == .off && !qv.isPinned, "Keep toggle turns off")
            select(name: "raw.bin", in: browser, table: table)
            await waitFor { qv.currentURL?.lastPathComponent == "raw.bin" }
        } else {
            check(false, "Quick View exposes Keep button")
        }

        if let qv,
            let buriedBehind = controller.layout.items(in: .rightPanel).first(where: {
                $0.id != qv.id
            })
        {
            controller.layout.selectInBackground(buriedBehind.id)
            check(
                controller.layout.selectedItem(in: .rightPanel)?.id == buriedBehind.id,
                "opposite panel shows another tab over Quick View")
            check(dispatch(.function(3), in: window), "F3 surfaces buried Quick View")
            check(
                controller.layout.selectedItem(in: .rightPanel)?.id == qv.id
                    && controller.layout.items(in: .rightPanel).contains { $0.id == qv.id }
                    && controller.layout.activePanel == .leftPanel
                    && window.firstResponder === table,
                "F3 brings buried Quick View forward without closing it or stealing activePanel")
        }

        check(dispatch(.function(3), in: window), "second F3 toggles frontmost Quick View closed")
        check(
            controller.layout.items(in: .rightPanel).allSatisfy { !($0 is QuickViewItem) },
            "following Quick View closed")

        let shiftF3 = KeyChord(String(UnicodeScalar(NSF3FunctionKey)!), .shift)
        check(dispatch(shiftF3, in: window), "⇧F3 opens standalone Quick View")
        let standalone = controller.layout.selectedItem(in: .leftPanel) as? QuickViewItem
        check(
            standalone != nil && standalone?.isFollowing == false
                && controller.layout.activePanel == .leftPanel,
            "⇧F3 opens non-following Quick View in the active panel")

        let quickHex = standalone.flatMap {
            Self.view(in: $0.viewController.view, id: "readOnlyHexView") as? HexView
        }
        check(
            quickHex != nil && window.firstResponder === quickHex
                && quickHex?.options == HexViewOptions(),
            "Hex Quick View focuses readOnlyHexView and starts with Edit's default options (16 bytes/row)"
        )
        let targetOptions = HexViewOptions(
            bytesPerRow: .fixed(8), grouping: 4, offsetBase: .decimal, textEncoding: .latin1,
            byteOrder: .littleEndian)
        defer { app.hexViewPreferences.options = HexViewOptions() }
        for (action, value) in [
            (#selector(HexEditorActions.setBytesPerRow(_:)), 8 as Any),
            (#selector(HexEditorActions.setGrouping(_:)), 4 as Any),
            (#selector(HexEditorActions.setOffsetBase(_:)), "decimal" as Any),
            (#selector(HexEditorActions.setTextEncoding(_:)), "latin1" as Any),
            (#selector(HexEditorActions.setByteOrder(_:)), "littleEndian" as Any),
        ] {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            item.representedObject = value
            _ = window.firstResponder?.tryToPerform(action, with: item)
        }
        check(
            quickHex?.options == targetOptions && app.hexViewPreferences.options == targetOptions,
            "View menu hex options update focused Hex Quick View via responder chain")

        check(dispatch(.function(4), in: window), "F4 inside Quick View promotes to editor")
        let promoted = controller.layout.selectedItem(in: .leftPanel) as? EditorItem
        check(
            promoted?.url.lastPathComponent == "raw.bin"
                && promoted?.hexView.options == targetOptions,
            "F4 from Quick View opens EditorItem in the same panel with shared hex options")
        for encoding in [
            HexViewOptions.TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian, .ebcdicCP037,
        ] {
            let item = NSMenuItem(
                title: encoding.displayName,
                action: #selector(HexEditorActions.setTextEncoding(_:)), keyEquivalent: "")
            item.representedObject = encoding.rawValue
            _ = window.firstResponder?.tryToPerform(
                #selector(HexEditorActions.setTextEncoding(_:)), with: item)
            promoted?.hexView.displayIfNeeded()
            check(
                promoted?.hexView.options.textEncoding == encoding
                    && quickHex?.options.textEncoding == encoding
                    && promoted?.isDirty == false,
                "View › Text Column switches to \(encoding.displayName) without modifying bytes")
        }
        app.hexViewPreferences.options = HexViewOptions()
        check(
            quickHex?.options == HexViewOptions() && promoted?.hexView.options == HexViewOptions(),
            "Shared hex option changes sync across open Quick View and editor")
        for item in [promoted as (any WorkspaceItem)?, standalone].compactMap({ $0 }) {
            item.willClose()
            controller.layout.remove(item.id)
        }
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)

        check(dispatch(.function(3), in: window), "F3 opens Quick View for auto-detach check")
        if let movedQV = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem {
            controller.layout.move(movedQV.id, to: .leftPanel)
            check(
                !movedQV.isFollowing && movedQV.isPinned,
                "moving following Quick View into source panel permanently detaches it")
            let pinHidden =
                Self.view(in: movedQV.viewController.view, id: "quickViewPinButton")?.isHidden
                ?? false
            check(pinHidden, "detached Quick View hides Keep button")
            movedQV.willClose()
            controller.layout.remove(movedQV.id)
        } else {
            check(false, "Quick View opened for auto-detach check")
        }
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
    }

    /// M7b checks (D61, docs/spec/browser.md#preview-pane-and-quick-view): structured Pretty | Text | Hex Quick View on real
    /// files, bounded truncation, and format overrides with an isolated `UserDefaults` suite.
    private func structuredQuickViewChecks(
        _ check: (Bool, String) -> Void, browser: BrowserItem, table: NSTableView,
        controller: MainWindowController, window: NSWindow
    ) async {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-structured-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        let minifiedJSON = #"{"name":"twin","list":[1,2,{"ok":true}],"n":12345678901234567890}"#
        guard makeStructuredFixtures(in: folder, minifiedJSON: minifiedJSON) else {
            return check(false, "create structured Quick View fixtures")
        }
        let savedFolder = browser.folder
        defer { browser.go(to: savedFolder) }
        browser.go(to: folder)
        await browser.listed()
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        select(name: "min.json", in: browser, table: table)
        _ = dispatch(.function(3), in: window)
        guard let qv = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem else {
            return check(false, "F3 opens Quick View for structured checks")
        }
        defer {
            qv.willClose()
            controller.layout.remove(qv.id)
            controller.layout.select(browser.id)
            window.makeFirstResponder(table)
        }

        func textView(of item: QuickViewItem) -> NSView? {
            Self.view(in: item.viewController.view, id: "structuredPreviewTextView")
        }
        func notice(of item: QuickViewItem) -> String? {
            let label =
                Self.view(in: item.viewController.view, id: "structuredPreviewNotice")
                as? NSTextField
            return label?.isHidden == false && label?.superview?.isHidden == false
                ? label?.stringValue : nil
        }
        func segments(of item: QuickViewItem) -> [String] {
            guard
                let control = Self.view(in: item.viewController.view, id: "quickViewModeControl")
                    as? NSSegmentedControl
            else { return [] }
            return (0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" }
        }
        func isModeControlHidden(_ item: QuickViewItem) -> Bool? {
            Self.view(in: item.viewController.view, id: "quickViewModeControl")?.isHidden
        }
        func open(_ name: String, until ready: @escaping (String) -> Bool) async -> String? {
            select(name: name, in: browser, table: table)
            await waitFor { qv.currentURL?.lastPathComponent == name }
            guard qv.currentURL?.lastPathComponent == name else { return nil }
            return await copiedQuickViewText(qv, until: ready)
        }
        func choose(_ mode: Int, of item: QuickViewItem) {
            let step = StepTiming.start("smoke: choose mode")
            defer { step?.end() }
            guard
                let control = Self.view(in: item.viewController.view, id: "quickViewModeControl")
                    as? NSSegmentedControl
            else { return }
            control.selectedSegment = mode
            _ = control.sendAction(control.action, to: control.target)
        }
        let lineCount: (String) -> Int = { $0.split(separator: "\n").count }

        let json = await open("min.json") { lineCount($0) >= 5 }
        check(
            json != nil && qv.activeMode == .pretty
                && segments(of: qv) == ["Pretty", "Text", "Hex"]
                && json?.contains("  \"name\": \"twin\"") == true
                && json?.contains("12345678901234567890") == true,
            "minified .json opens Pretty with Pretty | Text | Hex, indented and exact numbers")
        structuredPaletteCheck(check, in: window)
        quickViewDividerDragCheck(check, in: window, leftFraction: 0.35)
        choose(1, of: qv)
        let raw = await open("min.json") { $0 == minifiedJSON }
        check(
            raw == minifiedJSON && qv.activeMode == .text,
            "Text segment shows the raw minified .json")
        quickViewDividerDragCheck(check, in: window, leftFraction: 0.65)
        choose(0, of: qv)

        let bad = await open("bad.json") { $0 == "{\"a\":1," }
        check(
            bad != nil && notice(of: qv)?.contains("Invalid JSON") == true,
            "malformed .json shows raw text with an Invalid JSON notice")
        let xml = await open("min.xml") { lineCount($0) >= 3 }
        check(
            xml?.contains("<item id=\"1\">") == true && qv.activeMode == .pretty,
            "minified .xml pretty-prints")
        let plist = await open("bin.plist") { $0.contains("<key>name</key>") }
        check(
            plist.map(lineCount).map { $0 >= 4 } == true, "binary .plist shows pretty-printed XML")
        let csv = await open("data.csv") { $0.contains("│") }
        check(csv != nil, "pretty .csv shows aligned columns")
        let yaml = await open("conf.yaml") { $0.contains("name") }
        check(yaml != nil, "pretty .yaml shows text")

        func overflowsHorizontally(_ view: NSView?) -> Bool {
            guard let view else { return false }
            return view.subviews.compactMap { $0 as? NSScroller }.contains {
                $0.frame.width > $0.frame.height && !$0.isHidden && $0.isEnabled
            }
        }
        let wide = await open("wide.json") { $0.contains("end") }
        await waitFor { overflowsHorizontally(textView(of: qv)) }
        check(
            wide != nil && qv.activeMode == .pretty && overflowsHorizontally(textView(of: qv)),
            "Pretty .json with a very long line scrolls horizontally")
        do {
            defer {
                VirtualScrollers.preferredStyleOverride = nil
                NotificationCenter.default.post(
                    name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            }
            VirtualScrollers.preferredStyleOverride = .overlay
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            await waitFor { overflowsHorizontally(textView(of: qv)) }
            let previewText = textView(of: qv)
            let hBar = previewText?.subviews.compactMap { $0 as? VirtualScroller }.first {
                $0.frame.width > $0.frame.height
            }
            check(
                hBar?.scrollerStyle == .overlay && hBar?.alphaValue == 0
                    && overflowsHorizontally(previewText),
                "Quick View overlay horizontal scroller starts hidden when idle")
            if let previewText,
                let cg = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0,
                    wheel2: -24, wheel3: 0),
                let event = NSEvent(cgEvent: cg)
            {
                previewText.scrollWheel(with: event)
            }
            await waitFor { (hBar?.alphaValue ?? 0) > 0.9 }
            check(
                hBar?.isOverlayVisible == true && (hBar?.alphaValue ?? 0) > 0.9,
                "Quick View overlay horizontal scroller fades in on wheel scroll")

            VirtualScrollers.preferredStyleOverride = .legacy
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            await waitFor { hBar?.scrollerStyle == .legacy }
            check(
                hBar?.scrollerStyle == .legacy && hBar?.alphaValue == 1
                    && overflowsHorizontally(previewText),
                "Quick View switches live to visible legacy scrollers")
        }
        choose(1, of: qv)
        let wideText = await open("wide.json") { $0.hasPrefix("[\"www") }
        check(
            wideText != nil && qv.activeMode == .text && !overflowsHorizontally(textView(of: qv)),
            "Text mode wraps the same long line to the Quick View width")
        if let surface = textView(of: qv), let wideText,
            let command = app.registry.command(.editorTextWrapLines)
        {
            window.makeFirstResponder(surface)
            NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: surface, from: nil)
            check(app.dispatcher.perform(command, in: window), "Wrap Long Lines reaches Quick View")
            await waitFor { overflowsHorizontally(surface) }
            check(
                overflowsHorizontally(surface), "Quick View can unwrap Text without changing mode")
            check(app.dispatcher.perform(command, in: window), "Wrap Long Lines rewraps Quick View")
            await waitFor { !overflowsHorizontally(surface) }
            check(
                await copiedText(from: surface, expecting: wideText),
                "Quick View retains its selection through both changes")
        } else {
            check(false, "find the Wrap Long Lines command and Quick View text surface")
        }
        choose(0, of: qv)

        select(name: "blob.bin", in: browser, table: table)
        await waitFor { qv.currentURL?.lastPathComponent == "blob.bin" && qv.activeMode == .hex }
        check(
            qv.activeMode == .hex && isModeControlHidden(qv) == true,
            "unknown .bin opens Hex with the mode control hidden")
        let big = await open("big.json") { !$0.isEmpty }
        let shownBytes = big?.utf8.count ?? .max
        check(
            big != nil && shownBytes <= 140 * 1024
                && notice(of: qv)?.contains("Showing first") == true,
            "2.1 MiB .json shows a truncation notice with bounded text (\(shownBytes) bytes, notice: \(notice(of: qv) ?? "missing"))"
        )
        choose(2, of: qv)
        await waitFor {
            qv.activeMode == .hex
                && ((Self.view(in: qv.viewController.view, id: "readOnlyHexView") as? HexView)?
                    .length ?? 0) > 0
        }
        do {
            defer {
                VirtualScrollers.preferredStyleOverride = nil
                NotificationCenter.default.post(
                    name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            }
            VirtualScrollers.preferredStyleOverride = .overlay
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            let quickHex = Self.view(in: qv.viewController.view, id: "readOnlyHexView") as? HexView
            let vBar = quickHex?.subviews.compactMap { $0 as? VirtualScroller }.first {
                $0.frame.height > $0.frame.width
            }
            await waitFor { vBar?.isEnabled == true }
            check(
                vBar?.scrollerStyle == .overlay && vBar?.alphaValue == 0,
                "Quick View Hex overlay vertical scroller starts hidden when idle")
            if let quickHex,
                let cg = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -24,
                    wheel2: 0, wheel3: 0),
                let event = NSEvent(cgEvent: cg)
            {
                quickHex.scrollWheel(with: event)
            }
            await waitFor { (vBar?.alphaValue ?? 0) > 0.9 }
            check(
                vBar?.isOverlayVisible == true && (vBar?.alphaValue ?? 0) > 0.9,
                "Quick View Hex overlay vertical scroller fades in on wheel scroll")
            VirtualScrollers.preferredStyleOverride = .legacy
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            await waitFor { vBar?.scrollerStyle == .legacy }
            check(
                vBar?.scrollerStyle == .legacy && vBar?.alphaValue == 1,
                "Quick View Hex switches live to visible legacy scroller")
        }

        let stalls = StallGate(smoke: self)
        defer { stalls.close() }
        // The marker ends the text. Searching all of a near-limit text for it took 80 ms on
        // the main thread, which the stall gate counted as the app's work (#187).
        let markerTailCharacters = 16
        func endsWith(_ marker: String) -> (String) -> Bool {
            { $0.suffix(marker.count + markerTailCharacters).contains(marker) }
        }
        let nearLength = StructuredPreviewLoader.maxPrettyBytes - 4096
        let payload = String(repeating: "x", count: nearLength) + "near-limit-end"
        let nearPretty = "{\n  \"payload\": \"" + payload + "\"\n}"
        let nearRaw = "{\"payload\":\"" + payload + "\"}"
        let richObjects = (0..<4096).map { "  {\n    \"index\": \($0)\n  }" }
        let richPretty =
            "[\n" + (richObjects + ["  \"token-rich-end\""]).joined(separator: ",\n") + "\n]"
        await stalls.check("near-limit Quick View rendering and navigation", check) {
            let near = await open("near-limit.json", until: endsWith("near-limit-end"))
            check(
                StepTiming.measure("smoke: compare copied text") { near == nearPretty },
                "near-limit JSON copies in full through the responder chain")
            if let surface = textView(of: qv) {
                window.makeFirstResponder(surface)
                StepTiming.measure("smoke: move to end") {
                    NSApp.sendAction(
                        #selector(NSText.moveToEndOfDocument(_:)), to: surface, from: nil)
                }
                await settle(milliseconds: 100)
                StepTiming.measure("smoke: move to beginning") {
                    NSApp.sendAction(
                        #selector(NSText.moveToBeginningOfDocument(_:)), to: surface, from: nil)
                }
            } else {
                check(false, "near-limit Quick View has a text surface")
            }
            quickViewDividerDragCheck(check, in: window, leftFraction: 0.45)
            choose(1, of: qv)
            let rawNear = await open("near-limit.json", until: endsWith("near-limit-end"))
            check(
                StepTiming.measure("smoke: compare copied text") { rawNear == nearRaw },
                "near-limit Text wraps and copies in full")
            quickViewDividerDragCheck(check, in: window, leftFraction: 0.55)
            choose(0, of: qv)
        }
        await stalls.check("token-rich Quick View rendering and navigation", check) {
            let rich = await open("token-rich.json", until: endsWith("token-rich-end"))
            check(
                StepTiming.measure("smoke: compare copied text") { rich == richPretty },
                "token-rich JSON copies every object and marker exactly"
            )
            if let surface = textView(of: qv) {
                window.makeFirstResponder(surface)
                StepTiming.measure("smoke: move to end") {
                    NSApp.sendAction(
                        #selector(NSText.moveToEndOfDocument(_:)), to: surface, from: nil)
                }
                await settle(milliseconds: 100)
            } else {
                check(false, "token-rich Quick View has a text surface")
            }
            quickViewDividerDragCheck(check, in: window, leftFraction: 0.5)
        }

        await structuredOverrideChecks(check, folder: folder, browser: browser)
        check(
            app.sessions.sessions.isEmpty, "structured Quick View checks create zero EditorSessions"
        )
    }

    private func quickViewDividerDragCheck(
        _ check: (Bool, String) -> Void, in window: NSWindow, leftFraction: CGFloat
    ) {
        let step = StepTiming.start("smoke: divider drag")
        defer { step?.end() }
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        guard let content = window.contentView,
            let left = Self.view(in: content, id: SlotID.leftPanel.rawValue),
            let split = left.superview as? NSSplitView
        else { return check(false, "Quick View has a panel divider to drag") }
        let savedPosition = left.frame.width
        defer { split.setPosition(savedPosition, ofDividerAt: 0) }
        // Quick View's header can need more than the fraction leaves it in a small window.
        let available = split.bounds.width - split.dividerThickness
        let rightMinimum = split.arrangedSubviews.last?.fittingSize.width ?? 0
        let position = min(round(available * leftFraction), floor(available - rightMinimum))
        let start = split.convert(
            NSPoint(x: left.frame.maxX + split.dividerThickness / 2, y: split.bounds.midY),
            to: nil)
        let end = split.convert(NSPoint(x: position, y: split.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1)
        }
        guard let down = event(.leftMouseDown, at: start),
            let dragged = event(.leftMouseDragged, at: end),
            let up = event(.leftMouseUp, at: end)
        else { return check(false, "create panel-divider drag events") }
        // Split-view mouse-down tracks synchronously, so its remaining events must be queued.
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(dragged, atStart: true)
        // Synthetic window events can be consumed by activation; drive native divider tracking.
        split.mouseDown(with: down)
        window.layoutIfNeeded()
        check(
            abs(left.frame.width - position) <= 1,
            "Quick View divider drag retains \(Int(position)) pt left width after layout (got \(left.frame.width))"
        )
    }

    /// Persistent overrides go to a temp-folder `UserDefaults` suite so nothing reaches
    /// `~/Library/Preferences`.
    private func structuredOverrideChecks(
        _ check: (Bool, String) -> Void, folder: URL, browser: BrowserItem
    ) async {
        let suitePath = folder.appendingPathComponent("overrides").path
        guard let defaults = UserDefaults(suiteName: suitePath),
            let entry = browser.entries.first(where: { $0.name == "x.myconf" })
        else { return check(false, "override checks have an isolated suite and x.myconf") }
        defer { defaults.removePersistentDomain(forName: suitePath) }
        let overrides = PreviewFormatOverrides(defaults: defaults)
        let item = QuickViewItem(
            viewerFactory: app.viewerFactory, virtualTextFactory: app.virtualTextFactory,
            sessions: app.sessions, isFollowing: false,
            debounce: .zero, formatOverrides: overrides
        ) { _, _ in }
        defer { item.willClose() }
        // Never shown; the view needs a window to copy to the run's pasteboard.
        let host = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: true)
        host.isReleasedWhenClosed = false
        host.editingPasteboard = app.editingPasteboard
        let root = item.viewController.view
        host.contentView?.addSubview(root)
        defer { root.removeFromSuperview() }
        func choose(_ title: String) {
            guard
                let menu = (Self.view(in: root, id: "quickViewFormatButton") as? NSPopUpButton)?
                    .menu
            else { return }
            let index = menu.indexOfItem(withTitle: title)
            if index >= 0 { menu.performActionForItem(at: index) }
        }

        item.show(entry, scope: nil)
        check(item.activeMode == .hex, "unknown .myconf starts in Hex")
        choose("Properties")
        let shownText = await copiedQuickViewText(item) { $0.contains("key") }
        check(
            item.activeMode == .pretty && shownText != nil
                && overrides.override(forExtension: "myconf") == nil,
            "transient Properties override reclassifies .myconf without persisting")
        choose("Remember for .myconf")
        check(
            overrides.override(forExtension: "myconf") == .structured(.properties),
            "Remember for .ext persists the override in the isolated suite")
        item.show(nil, scope: nil)
        item.show(entry, scope: nil)
        check(
            item.activeMode == .pretty, "remembered override applies when the file is shown again")
        choose("Reset .myconf to Auto")
        check(
            item.activeMode == .hex && overrides.override(forExtension: "myconf") == nil,
            "Reset .ext to Auto removes the override")
    }

    func copiedQuickViewText(
        _ item: QuickViewItem, until ready: (String) -> Bool
    ) async -> String? {
        for _ in 0..<20 {
            guard let surface = item.preferredFirstResponder else {
                await settle(milliseconds: 20)
                continue
            }
            StepTiming.measure("smoke: select all and copy") {
                app.editingPasteboard.clearContents()
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: surface, from: nil)
                NSApp.sendAction(#selector(NSText.copy(_:)), to: surface, from: nil)
            }
            for _ in 0..<50 {
                await settle(milliseconds: 20)
                let copied = StepTiming.measure("smoke: read the pasteboard") {
                    app.editingPasteboard.string(forType: .string)
                }
                if let text = copied {
                    if StepTiming.measure("smoke: test copied text", { ready(text) }) {
                        return text
                    }
                    break
                }
            }
        }
        return nil
    }

    private static let wideLineLength = 3000
    private static let wideFileFillerLines = 400
    private static let overflowRatio: CGFloat = 2

    private func makeStructuredFixtures(in folder: URL, minifiedJSON: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func write(_ text: String, _ name: String) throws {
                try Data(text.utf8).write(to: folder.appendingPathComponent(name))
            }
            let payload = String(
                repeating: "x", count: StructuredPreviewLoader.maxPrettyBytes - 4096)
            try write("{\"payload\":\"" + payload + "near-limit-end\"}", "near-limit.json")
            let objects = (0..<4096).map { "{\"index\":\($0)}" }.joined(separator: ",")
            try write("[" + objects + ",\"token-rich-end\"]", "token-rich.json")
            try write(minifiedJSON, "min.json")
            try write("{\"a\":1,", "bad.json")
            let filler = String(repeating: "\"short\",\n", count: Self.wideFileFillerLines)
            try write(
                "[\"" + String(repeating: "w", count: Self.wideLineLength) + "\",\n" + filler
                    + "\"end\"]",
                "wide.json")
            try write(
                #"<root><item id="1">x</item><item id="2">y</item></root>"#, "min.xml")
            try write("name,age\nalice,30\nbob,4\n", "data.csv")
            try write("name: demo\nitems:\n  - 1\n  - true\n# note\n", "conf.yaml")
            try write("key=value\n# note\n", "x.myconf")
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["name": "x", "count": 1], format: .binary, options: 0)
            try plist.write(to: folder.appendingPathComponent("bin.plist"))
            try Data([0x00, 0xFF, 0x10, 0x80, 0x00]).write(
                to: folder.appendingPathComponent("blob.bin"))
            let record = "\"" + String(repeating: "x", count: 62) + "\",\n"
            let big = "[\n" + String(repeating: record, count: 34_000) + "\"end\"\n]\n"
            try write(big, "big.json")
            return true
        } catch {
            return false
        }
    }

    private func activePanelAndDirtySyncChecks(
        _ check: (Bool, String) -> Void, leftBrowser: BrowserItem, leftTable: NSTableView,
        rightBrowser: BrowserItem, rightTable: NSTableView,
        controller: MainWindowController, window: NSWindow
    ) async {
        controller.layout.select(rightBrowser.id)
        window.makeFirstResponder(rightTable)
        select(name: "raw.bin", in: rightBrowser, table: rightTable)
        check(dispatch(.function(4), in: window), "F4 in right panel opens editor")
        guard let editor = controller.layout.selectedItem(in: .leftPanel) as? EditorItem else {
            return check(false, "F4 in right panel opens EditorItem in .leftPanel")
        }
        check(
            controller.layout.slot(of: editor.id) == .leftPanel,
            "F4 opens EditorItem in the opposite panel (.leftPanel)")

        controller.layout.select(rightBrowser.id)
        window.makeFirstResponder(rightTable)
        select(name: "raw.bin", in: rightBrowser, table: rightTable)
        _ = dispatch(.function(3), in: window)
        let qv = controller.layout.selectedItem(in: .leftPanel) as? QuickViewItem

        try? editor.session.replace(
            0..<0, with: Data([0xAA]), selectionBefore: 0..<0, selectionAfter: 1..<1)
        await waitFor {
            qv.flatMap {
                Self.view(in: $0.viewController.view, id: "quickViewUnsavedBadge")?.isHidden
            } == false
        }
        check(
            editor.session.isDirty
                && qv.flatMap {
                    Self.view(in: $0.viewController.view, id: "quickViewUnsavedBadge")?.isHidden
                } == false,
            "dirty session updates Quick View with unsaved-edits badge")

        if let qv {
            await waitFor {
                (Self.view(in: qv.viewController.view, id: "readOnlyHexView") as? HexView)?
                    .dataSource?.length == editor.length
            }
            check(
                (Self.view(in: qv.viewController.view, id: "readOnlyHexView") as? HexView)?
                    .dataSource?.length == editor.length,
                "Quick View follows the dirty session’s changed length")
            controller.layout.select(qv.id)
            window.makeFirstResponder(qv.preferredFirstResponder)
            let sessionsBefore = app.sessions.sessions.count
            let tabsBefore = controller.layout.allItems.count
            check(
                dispatch(.function(4), in: window),
                "F4 inside Quick View focuses already-open editor")
            check(
                controller.layout.selectedItem(in: .leftPanel)?.id == editor.id
                    && controller.layout.activePanel == .leftPanel
                    && app.sessions.sessions.count == sessionsBefore
                    && controller.layout.allItems.count == tabsBefore,
                "F4 from Quick View focuses existing editor without duplicating session or tab")
        }

        editor.willClose()
        controller.layout.remove(editor.id)
        if let qv {
            qv.willClose()
            controller.layout.remove(qv.id)
        }
        controller.layout.select(leftBrowser.id)
        window.makeFirstResponder(leftTable)
    }

    private func cursorSweepCheck(
        _ check: (Bool, String) -> Void, browser: BrowserItem, table: NSTableView,
        preview: PreviewPaneViewController, controller: MainWindowController, window: NSWindow
    ) async {
        let sweepDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-sweep-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        defer { try? FileManager.default.removeItem(at: sweepDir) }
        let made = await Task.detached { Self.makeSweepFolder(sweepDir, count: 1_000) }.value
        guard made else { return check(false, "create 1,000-file sweep folder") }

        browser.go(to: sweepDir)
        await browser.listed()
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)

        let fdBefore = Self.openFileDescriptorCount()
        let openedPreview = dispatch(KeyChord("p", [.command, .shift]), in: window)
        check(
            openedPreview && controller.frameController.isPreviewPaneShown,
            "⇧⌘P opens preview pane before cursor sweep")
        table.selectRowIndexes([1], byExtendingSelection: false)
        let openedQV = dispatch(.function(3), in: window)
        let qv = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        check(
            openedQV && qv?.isFollowing == true,
            "F3 opens following Quick View before cursor sweep")

        let lastRow = min(1_000, table.numberOfRows - 1)
        let finalURL = sweepDir.appendingPathComponent(Self.sweepFinalName)
        if lastRow >= 1 {
            let stalls = StallGate(smoke: self)
            defer { stalls.close() }
            await stalls.check("1,000-file cursor sweep in Quick View and preview", check) {
                for row in 1...lastRow {
                    table.selectRowIndexes([row], byExtendingSelection: false)
                    if row % 50 == 0 { await settle(milliseconds: 1) }
                }
            }
        }
        func settled() -> Bool {
            guard lastRow == 1_000, let qv, qv.currentURL == finalURL,
                let hex = Self.view(in: qv.viewController.view, id: "readOnlyHexView") as? HexView,
                hex.window === window, !hex.isHiddenOrHasHiddenAncestor, !hex.visibleRect.isEmpty,
                let look = Self.quickLook(in: preview.view), look.window === window,
                !look.isHiddenOrHasHiddenAncestor, !look.visibleRect.isEmpty,
                look.previewItem?.previewItemURL == finalURL,
                Self.allText(in: preview.view, underID: "previewMetadata").contains(
                    Self.sweepFinalName)
            else { return false }
            hex.displayIfNeeded()
            return hex.dataSource?.cachedBytes(0..<UInt64(Self.sweepFinalBytes.count))
                == Self.sweepFinalBytes
        }
        await waitFor { settled() }
        check(
            settled(),
            "Quick View and preview pane settle on final swept file (\(Self.sweepFinalName))")
        check(
            app.sessions.sessions.isEmpty,
            "1,000-file cursor sweep creates zero EditorSessions (\(app.sessions.sessions.count))")
        check(
            controller.layout.activePanel == .leftPanel,
            "1,000-file cursor sweep keeps activePanel on the browser")

        if let qv {
            let closedQV = dispatch(.function(3), in: window)
            check(
                closedQV
                    && controller.layout.items(in: .rightPanel).allSatisfy {
                        !($0 is QuickViewItem)
                    },
                "F3 closes sweep Quick View")
            if controller.layout.item(qv.id) != nil {
                qv.willClose()
                controller.layout.remove(qv.id)
            }
        }
        if controller.frameController.isPreviewPaneShown {
            check(
                dispatch(KeyChord("p", [.command, .shift]), in: window)
                    && !controller.frameController.isPreviewPaneShown,
                "⇧⌘P hides sweep preview pane")
        }
        await waitFor { Self.openFileDescriptorCount() <= fdBefore + 16 }
        let fdAfter = Self.openFileDescriptorCount()
        check(
            fdAfter <= fdBefore + 16,
            "1,000-file sweep leaks no file descriptors (before \(fdBefore), after \(fdAfter))"
        )
    }

    func select(name: String, in browser: BrowserItem, table: NSTableView) {
        guard let index = browser.entries.firstIndex(where: { $0.name == name }) else { return }
        table.selectRowIndexes([index + 1], byExtendingSelection: false)
    }

    private func makePreviewFixtures(in folder: URL) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            let txt = folder.appendingPathComponent("hello.txt")
            try Data("Hello from Twin Panes preview\n".utf8).write(to: txt)
            let attr = Array("ok".utf8)
            _ = attr.withUnsafeBytes { bytes in
                setxattr(txt.path, "com.twinpanes.smoke", bytes.baseAddress, bytes.count, 0, 0)
            }
            let bin = folder.appendingPathComponent("raw.bin")
            try Data((0..<256).map { UInt8(truncatingIfNeeded: $0) }).write(to: bin)
            return true
        } catch {
            return false
        }
    }

    private static func quickLook(in view: NSView) -> QLPreviewView? {
        if let look = view as? QLPreviewView { return look }
        for child in view.subviews {
            if let look = quickLook(in: child) { return look }
        }
        return nil
    }

    nonisolated private static let sweepFinalName = "f0999.bin"
    nonisolated private static let sweepFinalBytes = Data([0xFF, 0x00, 0x42, 0x41])

    nonisolated private static func makeSweepFolder(_ folder: URL, count: Int) -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let exts = ["txt", "bin", "json", "dat"]
            let payload = Data([0x00, 0xFF, 0x41, 0x42])
            for index in 0..<count {
                let isFinal = index == count - 1
                let name =
                    isFinal
                    ? sweepFinalName : String(format: "f%04d.%@", index, exts[index % exts.count])
                let bytes = isFinal ? sweepFinalBytes : payload
                guard
                    fm.createFile(atPath: folder.appendingPathComponent(name).path, contents: bytes)
                else { return false }
            }
            return true
        } catch {
            return false
        }
    }

    private static func openFileDescriptorCount() -> Int {
        // Probe the process FD table directly rather than opendir("/dev/fd"), which
        // App Sandbox denies on macOS 15.
        var limit = rlimit()
        let upper: Int32 =
            getrlimit(RLIMIT_NOFILE, &limit) == 0 && limit.rlim_cur > 0
            ? Int32(min(limit.rlim_cur, 16_384)) : 4_096
        var count = 0
        for fd in 0..<upper where fcntl(fd, F_GETFD) != -1 {
            count += 1
        }
        return count
    }

    private static func allText(in root: NSView, underID id: String) -> String {
        guard let target = view(in: root, id: id) else { return "" }
        var parts: [String] = []
        func collect(_ view: NSView) {
            if let field = view as? NSTextField, !field.stringValue.isEmpty {
                parts.append(field.stringValue)
            }
            for child in view.subviews { collect(child) }
        }
        collect(target)
        return parts.joined(separator: " ")
    }
}
