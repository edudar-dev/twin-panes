import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    func lengthChangingEdits(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "smoke-length-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let initialByteCount: UInt8 = 16
        var model = Array(UInt8(0)..<initialByteCount)
        do { try Data(model).write(to: url) } catch {
            return check(false, "create length-changing sample: \(error)")
        }
        guard let item = app.openFile(url), let controller = app.controller(containing: item.id)
        else {
            return check(false, "open length-changing sample")
        }
        defer { item.willClose(); controller.layout.remove(item.id) }
        await settle()
        window.makeFirstResponder(item.hexView)
        for offset in [0, model.count / 2, model.count + 2] {
            item.hexView.go(to: UInt64(offset))
            type("AB", in: window)
            model.insert(0xAB, at: offset)
        }
        type("\t", in: window)
        for offset in [0, model.count / 2, model.count + 2] {
            item.hexView.go(to: UInt64(offset))
            type("Z", in: window)
            model.insert(0x5A, at: offset)
        }
        type("\u{7F}", in: window)
        model.removeLast()
        item.hexView.go(to: 0)
        let forwardDelete = String(decoding: [UInt16(NSDeleteFunctionKey)], as: UTF16.self)
        type(forwardDelete, in: window)
        model.removeFirst()
        item.hexView.select(2..<4)
        check(
            menu(#selector(NSText.cut(_:)), key: "x", in: window), "insert-mode Cut reaches editor")
        let cutLength = model.count - 2
        await waitFor { item.length == UInt64(cutLength) }
        model.removeSubrange(2..<4)
        check(
            NSPasteboard.general.setString("Hi", forType: .string), "set text paste for insertion")
        item.hexView.go(to: 2)
        check(
            menu(#selector(NSText.paste(_:)), key: "v", in: window),
            "insert-mode Paste reaches editor")
        model.insert(contentsOf: "Hi".utf8, at: 2)
        await waitFor { item.length == UInt64(model.count) }
        item.hexView.select(1..<3)
        check(
            menu(#selector(NSText.delete(_:)), key: "", modifiers: [], in: window),
            "insert-mode menu Delete reaches editor")
        model.removeSubrange(1..<3)
        check(
            menu(#selector(HexEditorActions.undo(_:)), key: "z", in: window),
            "undo length-changing delete")
        check(
            menu(
                #selector(HexEditorActions.redo(_:)), key: "z", modifiers: [.command, .shift],
                in: window), "redo length-changing delete")
        check(
            (try? item.read(0..<item.length)) == Data(model),
            "mixed insert/delete commands match byte model")
        await replace(check, item: item, model: &model, window: window)
        check(
            menu(#selector(HexEditorActions.editorSave(_:)), key: "s", in: window),
            "save length changes through menu")
        await waitFor { !item.isDirty && !item.isSaving }
        check(
            (try? Data(contentsOf: url)) == Data(model),
            "saved length-changing file matches byte model")
    }

    /// M9a D-k: ⌥⌘F shows the replace row; Replace with no match selected finds one,
    /// then replaces it with text of another length; Replace All replaces every Y.
    private func replace(
        _ check: (Bool, String) -> Void, item: HexEditorItem, model: inout [UInt8],
        window: NSWindow
    ) async {
        let root = item.viewController.view
        window.makeFirstResponder(item.hexView)
        item.hexView.go(to: 0)
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled")
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSTextField,
            let replace = app.registry.command(.editorReplace),
            let match = model.firstIndex(of: UInt8(ascii: "Z"))
        else { return check(false, "the find bar has a replace row and the sample a Z") }
        check(!replacement.isHidden, "⌥⌘F shows the replace row")
        field.stringValue = "Z"
        replacement.stringValue = "YY"
        let found = UInt64(match)..<UInt64(match + 1)
        check(app.dispatcher.perform(replace, in: window), "Replace runs")
        await waitFor { item.hexView.selection.range == found }
        check(item.hexView.selection.range == found, "Replace first finds the match")
        check(app.dispatcher.perform(replace, in: window), "Replace runs on the match")
        model.replaceSubrange(match..<match + 1, with: "YY".utf8)
        check((try? item.read(0..<item.length)) == Data(model), "Replace writes the bytes")
        guard let replaceAll = app.registry.command(.editorReplaceAll),
            model.contains(UInt8(ascii: "Y"))
        else { return check(false, "Replace All is a command and the sample has a Y") }
        field.stringValue = "Y"
        replacement.stringValue = "WW"
        check(app.dispatcher.perform(replaceAll, in: window), "Replace All runs")
        model = model.flatMap { $0 == UInt8(ascii: "Y") ? Array("WW".utf8) : [$0] }
        await waitFor { (try? item.read(0..<item.length)) == Data(model) }
        check((try? item.read(0..<item.length)) == Data(model), "Replace All writes every match")
        check(dispatch(.escape, in: window), "Esc closes the find bar")
    }

    /// M9a D-l: Replace All past `SpanRewrite.matchThreshold` rewrites the span from the
    /// first match to the last off the main actor, as one undo step, on a real file.
    func replaceAllPastTheThreshold(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "smoke-replace-all-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let matchCount = SpanRewrite.matchThreshold * 2
        do { try Data(String(repeating: "ab.", count: matchCount).utf8).write(to: url) } catch {
            return check(false, "create Replace All sample: \(error)")
        }
        guard let item = app.openFile(url), let controller = app.controller(containing: item.id)
        else { return check(false, "open Replace All sample") }
        defer { item.willClose(); controller.layout.remove(item.id) }
        await settle()
        window.makeFirstResponder(item.hexView)
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled")
        let root = item.viewController.view
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSTextField,
            let replaceAll = app.registry.command(.editorReplaceAll)
        else { return check(false, "the find bar has a replace row") }
        field.stringValue = "ab"
        replacement.stringValue = "XYZ"
        check(app.dispatcher.perform(replaceAll, in: window), "Replace All past the threshold runs")
        let model = Data(String(repeating: "XYZ.", count: matchCount).utf8)
        await waitFor { (try? item.read(0..<item.length)) == model }
        check(
            (try? item.read(0..<item.length)) == model,
            "Replace All past the threshold writes every match")
        check(item.session.undoStack.undoCount == 1, "Replace All past the threshold is one step")
        check(dispatch(.escape, in: window), "Esc closes the find bar")
    }

    func lengthChangingLargeSave(_ check: (Bool, String) -> Void, item: HexEditorItem) async {
        guard let window = item.hexView.window else {
            return check(false, "large edit has a window")
        }
        let originalLength = item.length
        item.isInsertMode = true
        window.makeFirstResponder(item.hexView)
        item.hexView.go(to: item.length)
        type("AB", in: window)
        let appendPlan = SavePlan(
            saved: item.session.savedTree, current: item.buffer.tree, diskMatchesSaved: true)
        check(
            appendPlan.ranges == [originalLength..<(originalLength + 1)],
            "4 GiB append saves only its new byte")
        do {
            let elapsed = try await ContinuousClock().measure { try await item.save() }
            print("  info appending to 4 GiB took \(elapsed)")
            check(item.length == originalLength + 1, "4 GiB append saved its length")
            item.hexView.go(to: item.length)
            type("\u{7F}", in: window)
            type("\u{7F}", in: window)
            let truncatePlan = SavePlan(
                saved: item.session.savedTree, current: item.buffer.tree, diskMatchesSaved: true)
            check(
                truncatePlan.ranges.isEmpty && !truncatePlan.changesNothing,
                "4 GiB tail deletion needs only truncation")
            try await item.save()
            check(
                (try FileIdentity(url: item.url)).size == originalLength - 1,
                "4 GiB tail deletion saves disk length")
        } catch { check(false, "large length-changing save: \(error)") }
    }
}
