import AppKit
import BrowserKit
import EditorKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import WebKit
import WorkspaceKit

extension SmokeTest {
    static let panelMinimum: CGFloat = 240
    /// A width at which the find bar used to grow a line while searching; at the panel
    /// minimum it has a line to spare for the progress bar.
    private static let findBarProbeWidth: CGFloat = 300
    /// How many times `settle` waits for a search to report.
    private static let searchSettles = 100

    /// Every editor surface in a panel dragged to its narrowest, on each side: the divider
    /// reaches the minimum, every control stays in the panel, and neither the find bar nor
    /// the inspector widens the panel or the window.
    func narrowEditorsFlow(_ check: (Bool, String) -> Void) async {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-narrow-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("bytes.bin")
        let plain = folder.appendingPathComponent("plain.txt")
        let note = folder.appendingPathComponent("note.md")
        let large = folder.appendingPathComponent("large.txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data((0..<4_096).map { UInt8($0 % 256) }).write(to: binary)
            try Data("one\r\ntwo\r\n".utf8).write(to: plain)
            try Data("# Title\n\n![image](missing.png)\n".utf8).write(to: note)
            try Data("one\ntwo\n".utf8).write(to: large)
            let handle = try FileHandle(forWritingTo: large)
            defer { try? handle.close() }
            try handle.truncate(atOffset: TextModeLimits.fileByteCount + 1)
        } catch {
            return check(false, "create the narrow-panel fixtures: \(error)")
        }

        let controller = app.openMainWindow()
        defer { controller.closeWithoutAsking() }
        guard let window = controller.window else {
            return check(false, "a window opens for the narrow-panel checks")
        }
        let frame = window.frame
        for slot in [SlotID.leftPanel, .rightPanel] {
            for (url, layouts) in [
                (binary, [MarkdownLayout?.none]), (plain, [nil]), (large, [nil]),
                (note, [.source, .split, .preview]),
            ] {
                guard let item = app.openFile(url, in: controller, slot: slot) else {
                    check(false, "open \(url.lastPathComponent) narrow")
                    continue
                }
                await item.finishTextLoad()
                for layout in layouts {
                    if let layout { item.setMarkdownLayout(layout) }
                    await item.finishMarkdownPreviewUpdates()
                    let name =
                        "\(url.lastPathComponent)\(layout.map { " \($0)" } ?? "") in the "
                        + (slot == .leftPanel ? "left" : "right") + " panel"
                    controller.layout.select(item.id)
                    window.makeFirstResponder(item.preferredFirstResponder)
                    setPanelDivider(in: window) { slot == .leftPanel ? 0 : $0 }
                    await settle()
                    expectNarrow(check, item: item, window: window, frame: frame, name)
                    if layout == .split {
                        expectBothHalves(check, item: item, name)
                    }

                    let findHandled = dispatch(KeyChord("f", .command), in: window)
                    await settle()
                    let findField = Self.view(in: item.viewController.view, id: "findField")
                    check(
                        findHandled && findField?.isHiddenOrHasHiddenAncestor == false,
                        "\(name) shows the find bar")
                    expectNarrow(
                        check, item: item, window: window, frame: frame, "\(name), find bar")
                    // Hex and large text stream their searches, with progress in the bar.
                    if url == binary || url == large {
                        setPanelDivider(in: window) {
                            slot == .leftPanel
                                ? Self.findBarProbeWidth : $0 - Self.findBarProbeWidth
                        }
                        await settle()
                        await expectSteadyFindBar(
                            check, field: findField as? NSSearchField, window: window, name)
                        setPanelDivider(in: window) { slot == .leftPanel ? 0 : $0 }
                        await settle()
                    }
                    _ = dispatch(.escape, in: window)
                    await settle()
                }
                if url == binary {
                    let inspectorHandled = dispatch(
                        KeyChord("i", [.command, .option]), in: window)
                    await settle()
                    let table = Self.view(in: item.viewController.view, id: "inspectorTable")
                    check(
                        inspectorHandled && table?.isHiddenOrHasHiddenAncestor == false,
                        "bytes.bin shows the inspector")
                    expectNarrow(
                        check, item: item, window: window, frame: frame,
                        "bytes.bin with the inspector")
                    _ = dispatch(KeyChord("i", [.command, .option]), in: window)
                }
                item.willClose()
                controller.layout.remove(item.id)
                await settle()
            }
        }
    }

    /// Quick View in the right panel dragged to its narrowest: the divider reaches the
    /// minimum with every header action inside the panel.
    func narrowQuickViewCheck(
        _ check: (Bool, String) -> Void, item: QuickViewItem, window: NSWindow
    ) async {
        let frame = window.frame
        let left = window.contentView.flatMap {
            Self.view(in: $0, id: SlotID.leftPanel.rawValue)
        }
        guard let savedWidth = left?.frame.width else {
            return check(false, "Quick View has a panel divider to narrow it with")
        }
        setPanelDivider(in: window) { $0 }
        await settle()
        window.layoutIfNeeded()
        let content = item.viewController.view
        let shown = Self.shownControls(in: content)
        let clipped = shown.filter {
            let rect = $0.convert($0.alignmentRect(forFrame: $0.bounds), to: content)
            let natural = $0.intrinsicContentSize.width
            return rect.minX < 0 || rect.maxX > content.bounds.maxX + 0.5
                || (natural != NSView.noIntrinsicMetric && rect.width < natural - 0.5)
        }
        check(
            !shown.isEmpty && abs(content.bounds.width - Self.panelMinimum) < 0.5
                && window.frame == frame && clipped.isEmpty,
            "Quick View narrows to the panel minimum with its controls whole "
                + "(\(content.bounds.width) pt, clipped "
                + "\(clipped.map { $0.accessibilityIdentifier() }))")
        setPanelDivider(in: window) { _ in savedWidth }
        await settle()
    }

    /// The bar is the same height while a search runs and once it has reported.
    private func expectSteadyFindBar(
        _ check: (Bool, String) -> Void, field: NSSearchField?, window: NSWindow, _ name: String
    ) async {
        guard let field, let rows = field.superview,
            let status = Self.view(in: rows, id: "findStatus") as? NSTextField
        else {
            return check(false, "\(name) has a find field to search with")
        }
        window.layoutIfNeeded()
        let idle = rows.frame.height
        field.stringValue = "no such bytes"
        field.sendAction(field.action, to: field.target)
        // Nothing awaits yet, so this is the bar with the search still running.
        window.layoutIfNeeded()
        let searching = rows.frame.height
        let ran = status.stringValue == "Searching…"
        for _ in 0..<Self.searchSettles where status.stringValue == "Searching…" {
            await settle()
        }
        window.layoutIfNeeded()
        check(
            ran && status.stringValue != "Searching…" && searching == idle
                && rows.frame.height == idle,
            "\(name) keeps the find bar's height through a search "
                + "(\(idle), \(searching), \(rows.frame.height) pt)")
    }

    /// The source and the preview each keep a share of a Split layout this narrow.
    private func expectBothHalves(
        _ check: (Bool, String) -> Void, item: EditorItem, _ name: String
    ) {
        let split = Self.firstSubview(ofType: NSSplitView.self, in: item.viewController.view)
        let widths = split?.arrangedSubviews.map(\.frame.width) ?? []
        check(
            widths.count == 2 && widths.allSatisfy { $0 > Self.panelMinimum / 4 },
            "\(name) shows both halves \(widths)")
    }

    private func expectNarrow(
        _ check: (Bool, String) -> Void, item: EditorItem, window: NSWindow, frame: NSRect,
        _ name: String
    ) {
        window.layoutIfNeeded()
        let editor = item.viewController.view
        let shown = Self.shownControls(in: editor)
        // Cut off by the panel, or laid out narrower than what it shows.
        let clipped = shown.filter {
            let rect = $0.convert($0.alignmentRect(forFrame: $0.bounds), to: editor)
            let natural = $0.intrinsicContentSize.width
            return rect.minX < 0 || rect.maxX > editor.bounds.maxX + 0.5
                || (natural != NSView.noIntrinsicMetric && rect.width < natural - 0.5)
        }
        // The note's image asks for folder access, above the preview.
        let lacksGrantButton =
            item.mode == .text && item.isMarkdownType && item.markdownLayout != .source
            && !shown.contains { $0.accessibilityIdentifier() == "markdownGrantAccess" }
        let width = editor.bounds.width
        check(
            abs(width - Self.panelMinimum) < 0.5 && window.frame == frame && clipped.isEmpty
                && !lacksGrantButton,
            "\(name) narrows to the panel minimum with its controls whole "
                + "(\(width) pt, window \(window.frame.width) pt, clipped "
                + "\(clipped.map { $0.accessibilityIdentifier() })"
                + (lacksGrantButton ? ", no folder access button)" : ")"))
    }

    /// The controls on show outside the file's own content.
    static func shownControls(in view: NSView) -> [NSControl] {
        guard !view.isHidden, !(view is NSScrollView), !(view is HexView), !(view is WKWebView)
        else { return [] }
        if let control = view as? NSControl {
            return (control as? NSTextField)?.isEditable == false ? [] : [control]
        }
        return view.subviews.flatMap { shownControls(in: $0) }
    }
}
