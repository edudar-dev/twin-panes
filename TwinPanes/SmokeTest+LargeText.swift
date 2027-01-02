import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// The large-text viewer in the running app (D75, docs/spec/editors.md#read-only-large-text-viewer): ⌃⌘T on a file
/// over the size limit shows it, laid out and drawn, and the banner's button leads back.
extension SmokeTest {
    func largeTextViewer(_ check: (Bool, String) -> Void, window: NSWindow) async {
        // Numbered lines of one length, just over the 16 MiB limit in all.
        let lineCount = 220_000
        let filler = " the quick brown fox jumps over the lazy dog, again and again and again\n"
        let line = { @Sendable (number: Int) in String(format: "%07d", number) + filler }
        let lineByteCount = UInt64(line(0).utf8.count)
        let shownLine = 150_000
        let start = UInt64(shownLine) * lineByteCount
        let selected = start..<(start + lineByteCount - 1)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-large-text-\(UUID().uuidString).log")
        let written = await Task.detached {
            (try? Data((0..<lineCount).map(line).joined().utf8).write(to: url)) != nil
        }.value
        defer { try? FileManager.default.removeItem(at: url) }
        let indexingQueue = OperationQueue()
        defer { indexingQueue.isSuspended = false }
        let indexer = BackgroundLineIndexer(queue: indexingQueue)
        guard written, let item = app.openFile(url, largeTextIndexer: indexer) else {
            return check(false, "write and open a file over the text-editing limit")
        }
        defer { discardLargeText(item) }
        await item.finishTextLoad()
        for _ in 0..<200 where item.textEncoding == nil { await settle(milliseconds: 20) }
        for _ in 0..<500 where item.statusText.contains("Indexing lines") {
            await settle(milliseconds: 20)
        }
        check(
            item.textEncoding != nil && !item.statusText.contains("Indexing lines"),
            "the large text file is indexed before editing")
        check(item.mode == .text && item.textView == nil, "a large text file opens in the viewer")
        item.setMode(.hex)
        window.layoutIfNeeded()
        item.hexView.select(selected)
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T is handled on a large file")
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .text, let surface = window.firstResponder as? NSView,
            surface !== item.hexView, item.textView == nil
        else { return check(false, "a file over the limit shows the large-text viewer") }
        let root = item.viewController.view
        let centre = surface.convert(
            NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
        check(
            item.hexView.isHidden && surface.frame.height > root.frame.height / 2
                && window.contentView?.hitTest(centre) === surface,
            "the viewer fills the editor and receives clicks")
        if let vBar = surface.subviews.compactMap({ $0 as? VirtualScroller }).first(where: {
            $0.frame.height > $0.frame.width
        }) {
            defer {
                VirtualScrollers.preferredStyleOverride = nil
                NotificationCenter.default.post(
                    name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            }
            let edge = surface.convert(NSPoint(x: vBar.frame.midX, y: vBar.frame.midY), to: nil)
            VirtualScrollers.preferredStyleOverride = .overlay
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            check(
                vBar.scrollerStyle == .overlay && vBar.alphaValue == 0
                    && window.contentView?.hitTest(edge) === surface,
                "large-text overlay scroller hides when idle and passes clicks through")
            VirtualScrollers.preferredStyleOverride = .legacy
            NotificationCenter.default.post(
                name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
            check(
                vBar.scrollerStyle == .legacy && vBar.alphaValue == 1
                    && window.contentView?.hitTest(edge) === vBar,
                "large-text legacy scroller remains visible and interactive")
        } else {
            check(false, "large-text viewer exposes a VirtualScroller")
        }
        check(
            Self.label("Read-only viewer (file exceeds 16 MiB text-editing limit)", in: root)
                && Self.button("Edit in Hex", in: root) != nil,
            "the banner says why the file is read-only and offers Edit in Hex")
        let copied = await copiedText(from: surface, expecting: String(line(shownLine).dropLast()))
        check(copied, "the viewer reads the file and Copy takes the selection made in Hex")
        if let state = item.restorableState, let saved = EditorItem.editorState(from: state) {
            guard let restored = try? EditorItem(url: url) else {
                return check(false, "reopen the large file for restoration")
            }
            restored.restoreView(saved)
            guard let layout = app.controller(containing: item.id)?.layout else {
                restored.willClose()
                return check(false, "find the window for the restored tab")
            }
            layout.insert(restored)
            await restored.finishTextLoad()
            for _ in 0..<200 where restored.textEncoding == nil { await settle(milliseconds: 20) }
            window.layoutIfNeeded()
            await settle()
            if let restoredSurface = restored.preferredFirstResponder {
                check(
                    await copiedText(
                        from: restoredSurface, expecting: String(line(shownLine).dropLast())),
                    "the shown restored tab reads its saved selection")
            } else {
                check(false, "the restored tab has a text surface")
            }
            check(
                restored.mode == .text && restored.textView == nil,
                "a large-text tab restores in the viewer")
            if let restoredState = restored.restorableState,
                let original = try? JSONSerialization.jsonObject(with: state.payload)
                    as? [String: Any],
                let returned = try? JSONSerialization.jsonObject(with: restoredState.payload)
                    as? [String: Any]
            {
                check(
                    original["topOffset"] as? UInt64 == returned["topOffset"] as? UInt64,
                    "a restored large-text tab keeps its top byte")
            } else {
                check(false, "capture the restored large-text position")
            }
            restored.setMode(.hex)
            check(
                restored.hexView.selection.range == selected,
                "a restored large-text selection carries to Hex")
            restored.willClose()
            layout.remove(restored.id)
            layout.select(item.id)
            window.makeFirstResponder(surface)
        } else {
            check(false, "capture the large-text tab for restoration")
        }
        check(drawsText(surface), "the viewer draws glyphs")
        check(press("f", modifiers: .command, in: window), "Find opens in the viewer")
        if let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let status = Self.view(in: root, id: "findStatus") as? NSTextField
        {
            field.stringValue = String(format: "%07d", shownLine)
            field.sendAction(field.action, to: field.target)
            for _ in 0..<200 where !status.stringValue.hasPrefix("Found") {
                await settle(milliseconds: 20)
            }
            check(status.stringValue.hasPrefix("Found"), "Find searches the large-text snapshot")
            if let findAll = app.registry.command(.editorFindAll) {
                check(app.dispatcher.perform(findAll, in: window), "Find All runs in the viewer")
                for _ in 0..<200 where !status.stringValue.contains("of") {
                    await settle(milliseconds: 20)
                }
                check(
                    status.stringValue.contains("of 1"),
                    "Find All counts the match: \(status.stringValue)")
            } else {
                check(false, "Find All is registered")
            }

        } else {
            check(false, "the viewer has a find field and status")
        }
        check(press("\u{1b}", modifiers: [], in: window), "Escape closes Find")
        check(!press("z", modifiers: .command, in: window), "Undo is off in the viewer")
        Self.button("Edit in Hex", in: root)?.performClick(nil)
        check(
            item.mode == .hex && window.firstResponder === item.hexView
                && item.hexView.selection.range == start..<(start + 7),
            "Edit in Hex returns to Hex with the found selection")
        item.setMode(.text)
        await item.finishTextLoad()
        for _ in 0..<200 where item.textEncoding == nil { await settle(milliseconds: 20) }
        window.makeFirstResponder(surface)
        check(
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: surface, from: nil),
            "Select All works in the viewer")
        app.editingPasteboard.clearContents()
        app.editingPasteboard.setString("copy sentinel", forType: .string)
        NSApp.sendAction(#selector(NSText.copy(_:)), to: surface, from: nil)
        for _ in 0..<200 where !item.statusText.contains("Selection too large to copy") {
            await settle(milliseconds: 20)
        }
        check(
            item.statusText.contains("Selection too large to copy")
                && app.editingPasteboard.string(forType: .string) == "copy sentinel",
            "Copy refuses the oversized selection without changing the pasteboard")
        Self.button("Edit in Hex", in: root)?.performClick(nil)
        check(
            item.mode == .hex && window.firstResponder === item.hexView
                && item.hexView.selection.range == 0..<item.length,
            "Edit in Hex returns with the Select All selection")

        item.hexView.go(to: start)
        item.hexView.insertText("21")
        item.hexView.select(start..<(start + lineByteCount))
        indexingQueue.isSuspended = true
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T returns to the viewer")
        await item.finishTextLoad()
        for _ in 0..<200 where item.textEncoding == nil { await settle(milliseconds: 20) }
        let progress = item.statusText.components(separatedBy: "Indexing lines… ")
            .last?.split(separator: "%").first.flatMap { Int($0) }
        check((progress ?? 0) > 0, "the Hex edit retains an indexed prefix")
        indexingQueue.isSuspended = false
        let edited = await copiedText(from: surface, expecting: "!" + line(shownLine).dropLast())
        check(edited, "the viewer shows a byte typed in Hex")
        item.setMode(.hex)
        let distantLine = 190_000
        let distantStart = UInt64(distantLine) * lineByteCount + 1
        item.hexView.select(distantStart..<(distantStart + lineByteCount * 2))
        item.setMode(.text)
        await item.finishTextLoad()
        let distantText = line(distantLine) + line(distantLine + 1)
        check(
            await copiedText(from: surface, expecting: distantText),
            "Copy reads across uncached lines")
        await longLineViewer(check)
        await sparseLargeText(check, window: window)
        await utf16LargeText(check, window: window)
    }

    private func longLineViewer(_ check: (Bool, String) -> Void) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-long-line-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        guard
            (try? Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1).write(
                to: url)) != nil,
            let item = app.openFile(url)
        else { return check(false, "write and open a long-line file") }
        defer { discardLargeText(item) }
        await item.finishTextLoad()
        check(
            item.mode == .text && item.textView == nil
                && Self.label(
                    "Read-only viewer (line exceeds 64 KiB text-editing limit)",
                    in: item.viewController.view),
            "a long-line text file opens in the viewer")
        item.setMode(.hex)
        let stalls = StallGate(smoke: self)
        defer { stalls.close() }
        await stalls.check("showing a long line in Text", check) {
            item.setMode(.text)
            await item.finishTextLoad()
            item.viewController.view.window?.layoutIfNeeded()
        }
        guard let surface = item.viewController.view.window?.firstResponder as? NSView else {
            return check(false, "the long-line viewer takes focus")
        }
        if let window = surface.window, let next = app.registry.command(.nextByteBookmark),
            let bar = surface.subviews.compactMap({ $0 as? VirtualScroller }).first(where: {
                $0.frame.width > $0.frame.height
            })
        {
            let column: UInt64 = 2_000
            item.session.toggleByteBookmark(at: column)
            check(app.dispatcher.perform(next, in: window), "jump to a long-line bookmark")
            let revealed = await waitUntil { bar.doubleValue > 0 }
            check(revealed, "the viewer reveals the marked column")
            item.session.toggleByteBookmark(at: column)
        } else {
            check(false, "find the long-line viewer's horizontal scroller")
        }
        var marksDrawn = false
        for _ in 0..<200 where !marksDrawn {
            await settle(milliseconds: 20)
            marksDrawn = Self.hasContinuationMarks(surface)
        }
        check(
            marksDrawn, "continuation rows draw repeated gutter marks distinct from the line number"
        )
    }

    /// Consecutive continuation rows have the same visible mark, unlike the first row's
    /// line number. Compare the rendered gutter, excluding its separator and background.
    private static func hasContinuationMarks(_ view: NSView) -> Bool {
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return false
        }
        view.cacheDisplay(in: view.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / view.bounds.width
        let textFontSize: CGFloat = 13
        let gutterFontSize: CGFloat = 10
        let gutterPadding: CGFloat = 6
        let reservedDigits: CGFloat = 3
        let topInset: CGFloat = 4
        let rowSpacing: CGFloat = 3
        let font = NSFont.monospacedSystemFont(ofSize: textFontSize, weight: .regular)
        let rowHeight = (font.ascender - font.descender + font.leading).rounded(.up) + rowSpacing
        let gutterFont = NSFont.monospacedDigitSystemFont(ofSize: gutterFontSize, weight: .regular)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: gutterFont]).width
        let width = Int((reservedDigits * digitWidth + gutterPadding * 2 - 2) * scale)
        let height = Int(rowHeight * scale)
        guard width > 0, height > 0, image.pixelsHigh >= Int((topInset + rowHeight * 3) * scale)
        else { return false }
        func pixels(row: Int, flipped: Bool) -> [NSColor] {
            let start = Int((topInset + CGFloat(row) * rowHeight) * scale)
            return (0..<height).flatMap { dy in
                let y = flipped ? image.pixelsHigh - 1 - start - dy : start + dy
                return (0..<width).compactMap { image.colorAt(x: $0, y: y) }
            }
        }
        return [false, true].contains { flipped in
            let first = pixels(row: 0, flipped: flipped)
            let second = pixels(row: 1, flipped: flipped)
            let third = pixels(row: 2, flipped: flipped)
            return second == third && first != second && Set(second).count > 1
        }
    }

    private func sparseLargeText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let size: UInt64 = 4 << 30
        let tail = "tail marker\n"
        let header = String(repeating: "a log line\n", count: 6000)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-sparse-text-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                return check(false, "create sparse text fixture")
            }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.truncate(atOffset: size)
            try file.write(contentsOf: Data(header.utf8))
            try file.seek(toOffset: size - UInt64(tail.utf8.count))
            try file.write(contentsOf: Data(tail.utf8))
        } catch {
            return check(false, "write sparse text fixture: \(error)")
        }
        malloc_zone_pressure_relief(nil, 0)
        let before = Self.footprint()
        let clock = ContinuousClock()
        let indexingQueue = OperationQueue()
        indexingQueue.isSuspended = true
        defer { indexingQueue.isSuspended = false }
        let indexer = BackgroundLineIndexer(queue: indexingQueue)
        var opened: EditorItem?
        let opening = clock.measure { opened = app.openFile(url, largeTextIndexer: indexer) }
        print("  info opening 4 GiB text in a tab took \(opening)")
        guard let item = opened else {
            return check(false, "open sparse text fixture")
        }
        defer { discardLargeText(item) }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .text, item.textView == nil,
            let surface = window.firstResponder as? NSView,
            let scroller = surface.subviews.compactMap({ $0 as? NSScroller }).first(where: {
                $0.frame.height > $0.frame.width
            })
        else { return check(false, "4 GiB text opens in the viewer with a scroller") }
        for _ in 0..<200 where item.textEncoding == nil { await settle(milliseconds: 20) }
        let stalls = StallGate(smoke: self)
        defer { stalls.close() }
        await stalls.check("jumping and scrolling in 4 GiB text", check) {
            let steps = 20
            for step in 0...steps {
                scroller.doubleValue = Double(step) / Double(steps)
                _ = scroller.target?.perform(scroller.action, with: scroller)
                surface.display()
                await settle(milliseconds: 5)
            }
        }
        if let wrap = app.registry.command(.editorTextWrapLines) {
            check(
                app.dispatcher.perform(wrap, in: window), "Wrap Long Lines reaches the 4 GiB viewer"
            )
            await stalls.check("jumping and scrolling in wrapped 4 GiB text", check) {
                for fraction in [0.0, 0.5, 1.0] {
                    scroller.doubleValue = fraction
                    _ = scroller.target?.perform(scroller.action, with: scroller)
                    await settle()
                    surface.display()
                }
            }
            check(
                scroller.doubleValue == 1 && drawsText(surface),
                "wrapped 4 GiB text can reach and display its tail")
            check(app.dispatcher.perform(wrap, in: window), "the 4 GiB viewer returns to unwrapped")
        } else {
            check(false, "find Wrap Long Lines in the text command catalog")
        }
        let progress = item.statusText.components(separatedBy: "Indexing lines… ")
            .last?.split(separator: "%").first.flatMap { UInt64($0) }
        guard let state = item.restorableState,
            let payload = try? JSONSerialization.jsonObject(with: state.payload) as? [String: Any],
            let top = payload["topOffset"] as? UInt64
        else { return check(false, "save the sparse viewer position") }
        if let progress {
            let roundedFrontier = size * min(progress + 1, 100) / 100
            check(top > roundedFrontier, "the scroller jumps past the indexing frontier")
        } else {
            check(false, "read indexing progress at the sparse jump")
        }
        indexingQueue.isSuspended = false
        for _ in 0..<3000 where item.statusText.contains("Indexing lines") {
            await settle(milliseconds: 20)
        }
        if let locked = item.restorableState,
            let payload = try? JSONSerialization.jsonObject(with: locked.payload) as? [String: Any],
            let lockedTop = payload["topOffset"] as? UInt64
        {
            let displacement = lockedTop > top ? lockedTop - top : top - lockedTop
            let checkpointSpan: UInt64 = 64 * 1024
            check(
                !item.statusText.contains("Indexing lines") && displacement <= checkpointSpan,
                "the visible bytes stay in place when indexing locks in")
        } else {
            check(false, "capture the locked-in sparse viewer position")
        }
        if let before, let after = Self.footprint() {
            let growth = after > before ? after - before : 0
            let budget: UInt64 = 96 * 1024 * 1024
            check(
                growth <= budget,
                "4 GiB viewer footprint growth stays below 96 MiB (\(growth) bytes)")
        } else {
            check(false, "read the 4 GiB viewer footprint")
        }
        check(press("f", modifiers: .command, in: window), "Find opens on 4 GiB text")
        guard
            let field = Self.view(in: item.viewController.view, id: "findField") as? NSSearchField,
            let status = Self.view(in: item.viewController.view, id: "findStatus") as? NSTextField
        else { return check(false, "4 GiB text has a find field") }
        field.stringValue = tail.trimmingCharacters(in: .newlines)
        field.sendAction(field.action, to: field.target)
        for _ in 0..<3000 where !status.stringValue.hasPrefix("Found") {
            await settle(milliseconds: 20)
        }
        check(status.stringValue.hasPrefix("Found"), "Find reaches the sparse file tail")
        if let findAll = app.registry.command(.editorFindAll) {
            check(app.dispatcher.perform(findAll, in: window), "Find All runs on 4 GiB text")
            for _ in 0..<3000 where !status.stringValue.contains("of") {
                await settle(milliseconds: 20)
            }
            check(status.stringValue.contains("of 1"), "Find All counts the sparse tail match")
        } else {
            check(false, "Find All is registered for 4 GiB text")
        }
        check(press("\u{1b}", modifiers: [], in: window), "Escape closes sparse Find")
        item.setMode(.hex)
        let start = size - UInt64(tail.utf8.count)
        check(item.hexView.selection.range == start..<(size - 1), "tail selection carries to Hex")
        item.setMode(.text)
        await item.finishTextLoad()
        check(press("l", modifiers: .command, in: window), "Go to Line opens on 4 GiB text")
        for _ in 0..<50 where window.attachedSheet == nil { await settle(milliseconds: 20) }
        guard let sheet = window.attachedSheet,
            let line = Self.editableField(in: sheet.contentView)
        else { return check(false, "4 GiB Go to Line has a field") }
        line.stringValue = "2"
        Self.button("Go", in: sheet.contentView)?.performClick(nil)
        for _ in 0..<200 where window.attachedSheet != nil { await settle(milliseconds: 20) }
        for _ in 0..<500 where !item.statusText.contains("Line 2, Column 1") {
            await settle(milliseconds: 20)
        }
        check(
            item.statusText.contains("Line 2, Column 1"), "Go to Line reaches line 2 in 4 GiB text")
    }

    private func utf16LargeText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let line = String(repeating: "a", count: 1024) + " needle\n"
        let lineCount = 8192
        let samples: [(String, String.Encoding, [UInt8])] = [
            ("UTF-16 LE", .utf16LittleEndian, [0xff, 0xfe]),
            ("UTF-16 BE", .utf16BigEndian, [0xfe, 0xff]),
        ]
        for (name, encoding, bom) in samples {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("smoke-utf16-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: url) }
            let written = await Task.detached {
                guard let encoded = String(repeating: line, count: lineCount).data(using: encoding)
                else { return false }
                var bytes = Data(bom)
                bytes.append(encoded)
                return (try? bytes.write(to: url)) != nil
            }.value
            guard written, let item = app.openFile(url) else {
                check(false, "write and open \(name) fixture")
                continue
            }
            defer { discardLargeText(item) }
            await item.finishTextLoad()
            guard item.mode == .text, item.textView == nil,
                let surface = window.firstResponder as? NSView
            else {
                check(false, "\(name) opens in the large-text viewer")
                continue
            }
            for _ in 0..<200 where !item.statusText.contains(name) {
                await settle(milliseconds: 20)
            }
            check(item.statusText.contains(name), "the BOM selects \(name)")
            check(press("l", modifiers: .command, in: window), "Go to Line opens in \(name)")
            for _ in 0..<50 where window.attachedSheet == nil { await settle(milliseconds: 20) }
            guard let sheet = window.attachedSheet,
                let field = Self.editableField(in: sheet.contentView)
            else {
                check(false, "Go to Line has a field for \(name)")
                continue
            }
            field.stringValue = "2"
            Self.button("Go", in: sheet.contentView)?.performClick(nil)
            for _ in 0..<200 where window.attachedSheet != nil { await settle(milliseconds: 20) }
            for _ in 0..<500 where !item.statusText.contains("Line 2, Column 1") {
                await settle(milliseconds: 20)
            }
            check(
                item.statusText.contains("Line 2, Column 1"), "Go to Line counts \(name) code units"
            )
            item.setMode(.hex)
            let lineStart = UInt64(bom.count + line.utf16.count * 2)
            check(
                item.hexView.selection.range == lineStart..<lineStart,
                "the second line starts at the aligned byte")
            item.setMode(.text)
            await item.finishTextLoad()
            for _ in 0..<200 where !item.statusText.contains(name) {
                await settle(milliseconds: 20)
            }
            check(press("f", modifiers: .command, in: window), "Find opens in \(name)")
            guard
                let find = Self.view(in: item.viewController.view, id: "findField")
                    as? NSSearchField,
                let status = Self.view(in: item.viewController.view, id: "findStatus")
                    as? NSTextField
            else { check(false, "\(name) has a find field"); continue }
            find.stringValue = "needle"
            find.sendAction(find.action, to: find.target)
            for _ in 0..<200 where !status.stringValue.hasPrefix("Found") {
                await settle(milliseconds: 20)
            }
            check(
                status.stringValue.hasPrefix("Found"),
                "Find searches aligned \(name) text: \(status.stringValue)")
            _ = press("\u{1b}", modifiers: [], in: window)
            item.setMode(.hex)
            let matchStart = lineStart + UInt64((line.utf16.count - "needle\n".utf16.count) * 2)
            check(
                item.hexView.selection.range
                    == matchStart..<(matchStart + UInt64("needle".utf16.count * 2)),
                "Find selects the aligned \(name) match")
            item.hexView.select(2..<4)
            item.setMode(.text)
            await item.finishTextLoad()
            for _ in 0..<200 where !item.statusText.contains(name) {
                await settle(milliseconds: 20)
            }
            guard
                let popUp = Self.view(in: item.viewController.view, id: "editorEncoding")
                    as? NSPopUpButton
            else { check(false, "\(name) has an encoding picker"); continue }
            let opposite = name == "UTF-16 LE" ? "UTF-16 BE" : "UTF-16 LE"
            popUp.selectItem(withTitle: opposite)
            _ = popUp.target?.perform(popUp.action, with: popUp)
            await item.finishTextLoad()
            for _ in 0..<200 where !item.statusText.contains(opposite) {
                await settle(milliseconds: 20)
            }
            check(
                await copiedText(from: surface, expecting: "\u{6100}"),
                "reinterpreting \(name) changes the decoded text")
            popUp.selectItem(withTitle: "Automatic")
            _ = popUp.target?.perform(popUp.action, with: popUp)
            await item.finishTextLoad()
            for _ in 0..<200 where !item.statusText.contains(name) {
                await settle(milliseconds: 20)
            }
            check(
                await copiedText(from: surface, expecting: "a"),
                "Automatic restores \(name) decoding")
        }
    }

    private static func editableField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { editableField(in: $0) }.first
    }

    /// Whether Copy puts `expected` on the pasteboard, asked until the viewer has the text.
    func copiedText(from surface: NSView, expecting expected: String) async -> Bool {
        for _ in 0..<200 {
            app.editingPasteboard.clearContents()
            NSApp.sendAction(#selector(NSText.copy(_:)), to: surface, from: nil)
            await settle(milliseconds: 20)
            if app.editingPasteboard.string(forType: .string) == expected { return true }
        }
        return false
    }

    private static func label(_ text: String, in view: NSView) -> Bool {
        (view as? NSTextField)?.stringValue == text && !view.isHiddenOrHasHiddenAncestor
            || view.subviews.contains { label(text, in: $0) }
    }

    private func discardLargeText(_ item: EditorItem) {
        item.discardChanges()
        item.willClose()
        app.controller(containing: item.id)?.layout.remove(item.id)
    }
}
