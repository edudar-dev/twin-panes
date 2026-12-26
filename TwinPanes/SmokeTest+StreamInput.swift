import AppKit
import EditorKit
import HexViewKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// Live heap growth allowed for the 20 MiB Insert from File: the add buffer keeps 4 MiB
    /// of pages (about 4 MiB in all), and holding the input would add 20 MiB more.
    private static let insertHeapBudgetBytes = 12 * 1024 * 1024

    /// Verifies streamed Insert from File and large (>16 MiB) Paste in the running,
    /// sandboxed app: menu wiring, bounded memory and main-thread latency (`StallGate`),
    /// single undo step, and save round-trips (issue #22, docs/spec/editors.md#hex-mode).
    func streamInput(_ check: (Bool, String) -> Void, in controller: MainWindowController) async {
        guard let window = controller.window else {
            return check(false, "stream input: window exists")
        }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(
            "smoke-stream-input-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return check(false, "stream input: create temp folder")
        }
        let targetURL = folder.appendingPathComponent("target.bin")
        let insertURL = folder.appendingPathComponent("payload-20mib.bin")
        let original = Data("HEADER00TAIL".utf8)
        let payloadSize = 20 * 1024 * 1024
        guard (try? original.write(to: targetURL)) != nil else {
            return check(false, "stream input: write target file")
        }
        let wrotePayload = await Task.detached { () -> Bool in
            guard FileManager.default.createFile(atPath: insertURL.path, contents: nil),
                let handle = try? FileHandle(forWritingTo: insertURL)
            else { return false }
            defer { try? handle.close() }
            let chunk = Data(repeating: 0x5A, count: 1024 * 1024)
            do {
                for _ in 0..<(payloadSize / chunk.count) { try handle.write(contentsOf: chunk) }
                return true
            } catch { return false }
        }.value
        guard wrotePayload else { return check(false, "stream input: write 20 MiB payload") }

        guard let item = app.openFile(targetURL),
            let editorController = app.controller(containing: item.id)
        else {
            return check(false, "stream input: open target in hex editor")
        }
        defer {
            item.willClose()
            editorController.layout.remove(item.id)
        }
        await settle(milliseconds: 50)
        window.makeFirstResponder(item.hexView)

        // Verify Edit › Insert from File… menu item exists and is enabled in Hex mode.
        let editMenu = NSApp.mainMenu?.item(withTitle: "Edit")?.submenu
        let insertMenuItem = editMenu?.items.first {
            $0.action == #selector(HexEditorActions.insertFromFile(_:))
        }
        check(insertMenuItem != nil, "Edit menu includes Insert from File…")
        if let insertMenuItem, let action = insertMenuItem.action {
            var responder: NSResponder? = window.firstResponder
            var validated = false
            while let current = responder {
                if current.responds(to: action),
                    let validator = current as? NSMenuItemValidation
                {
                    validated = validator.validateMenuItem(insertMenuItem)
                    break
                }
                responder = current.nextResponder
            }
            check(validated, "Insert from File… is enabled in Hex mode")
        }

        let stalls = StallGate(smoke: self)
        defer { stalls.close() }

        // 1. Streamed Insert from File (20 MiB > 16 MiB) under StallGate + heap check.
        item.hexView.select(6..<6)
        var heapBefore = 0
        await stalls.check("streaming 20 MiB Insert from File", check) {
            heapBefore = Self.liveHeapBytes()
            item.insertFile(at: insertURL)
            for _ in 0..<2_000 {
                if !item.isStreamingInput { break }
                await settle(milliseconds: 10)
            }
        }
        check(!item.isStreamingInput, "20 MiB Insert from File finished")
        let heapGrowth = Self.liveHeapBytes() - heapBefore
        print(
            String(
                format: "  info 20 MiB Insert from File live heap growth: %.1f MiB",
                Double(heapGrowth) / (1024 * 1024)))
        check(
            heapGrowth < Self.insertHeapBudgetBytes,
            "20 MiB Insert from File keeps live heap growth bounded (< 12 MiB)")
        check(
            item.length == UInt64(original.count + payloadSize),
            "20 MiB Insert from File updated length (\(item.length))")
        check(
            (try? item.read(0..<8)) == Data([0x48, 0x45, 0x41, 0x44, 0x45, 0x52, 0x5A, 0x5A]),
            "20 MiB Insert from File bytes match at boundary")
        check(
            Self.view(in: item.viewController.view, id: "streamProgressBar")?.isHidden == true,
            "stream progress bar hides after Insert from File completes")

        // Save round-trip + single Undo round-trip.
        do {
            try await item.save()
            let diskSize =
                (try? fm.attributesOfItem(atPath: targetURL.path)[.size] as? UInt64) ?? 0
            check(
                diskSize == UInt64(original.count + payloadSize),
                "saving after 20 MiB Insert from File writes full length on disk")
        } catch {
            check(false, "saving after 20 MiB Insert from File failed: \(error)")
        }
        check(
            menu(#selector(HexEditorActions.undo(_:)), key: "z", in: window),
            "Undo Insert from File")
        await settle(milliseconds: 50)
        check(
            item.length == UInt64(original.count)
                && (try? item.read(0..<UInt64(original.count))) == original,
            "single Undo restores original bytes after 20 MiB Insert from File")
        try? await item.save()

        // 2. Streamed Paste above 16 MiB (18 MiB ASCII in text column) through Edit › Paste.
        let pasteSize = HexCopy.maxBytes + 2 * 1024 * 1024
        let pasteData = Data(repeating: 0x42, count: pasteSize)  // 'B'
        app.editingPasteboard.clearContents()
        check(
            app.editingPasteboard.setData(pasteData, forType: .string),
            "set 18 MiB UTF-8 payload on pasteboard")
        // Switch to text column via Tab so ASCII paste applies cleanly.
        let tab = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\t",
            charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)
        if let tab { item.hexView.keyDown(with: tab) }
        item.hexView.select(6..<6)

        await stalls.check("streaming 18 MiB Paste", check) {
            _ = menu(#selector(NSText.paste(_:)), key: "v", in: window)
            for _ in 0..<2_000 {
                if !item.isStreamingInput { break }
                await settle(milliseconds: 10)
            }
        }
        app.editingPasteboard.clearContents()
        check(!item.isStreamingInput, "18 MiB Paste finished")
        check(
            item.length == UInt64(original.count + pasteSize),
            "18 MiB Paste updated length (\(item.length))")
        check(
            (try? item.read(0..<8)) == Data("HEADERBB".utf8),
            "18 MiB Paste bytes match at boundary")
        check(menu(#selector(HexEditorActions.undo(_:)), key: "z", in: window), "Undo 18 MiB Paste")
        await settle(milliseconds: 50)
        check(
            item.length == UInt64(original.count) && !item.isDirty,
            "single Undo restores clean state after 18 MiB Paste")
    }

    /// Bytes of allocations still held, in all malloc zones. Unlike `footprint()` it leaves
    /// out freed pages the allocator keeps and drawing surfaces, which swing by more than
    /// 10 MiB between identical runs (#254).
    private static func liveHeapBytes() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return statistics.size_in_use
    }
}
