import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// Text › Line Endings and the header's pop-up in the running app (D72, D73, docs/spec/editors.md#editable-text-mode): the real menu items down the responder chain, then undo.
extension SmokeTest {
    private static let lineEndingsMenuTitle = "Line Endings"
    private static let lineEndingPopUpID = "editorLineEndings"

    func convertLineEndingsInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-line-endings-\(UUID().uuidString).txt")
        let original = Data("one\r\ntwo\r\nthree\r\n".utf8)
        guard (try? original.write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the Line Endings sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView),
            let menu = NSApp.mainMenu?.items.first(where: { $0.title == "Text" })?.submenu,
            let endings = menu.items.first(where: { $0.title == Self.lineEndingsMenuTitle })?
                .submenu,
            let lf = endings.items.first(where: { $0.title == "LF" }),
            let crlf = endings.items.first(where: { $0.title == "CRLF" }),
            let popUp = Self.view(in: item.viewController.view, id: Self.lineEndingPopUpID)
                as? NSPopUpButton
        else { return check(false, "the sample opens in Text with a Text > Line Endings menu") }

        // Validation sets the checkmarks.
        let offersLF = isEnabledAsMenuItem(lf, in: window)
        let offersCRLF = isEnabledAsMenuItem(crlf, in: window)
        check(
            crlf.state == .on && lf.state == .off && popUp.titleOfSelectedItem == "CRLF"
                && item.statusText.contains("CRLF") && popUp.isEnabled,
            "the menu, header and status line show CRLF: \(item.statusText)")
        check(
            offersLF && !offersCRLF,
            "only the other endings are offered")

        sendAsMenuItem(lf, in: window)
        await item.finishTextLoad()
        let converted = Data("one\ntwo\nthree\n".utf8)
        _ = isEnabledAsMenuItem(lf, in: window)
        check(
            (try? item.read(0..<item.length)) == converted && textView.string == "one\ntwo\nthree\n"
                && item.isDirty && lf.state == .on && popUp.titleOfSelectedItem == "LF"
                && item.statusText.contains("LF") && !item.statusText.contains("CRLF"),
            "Text > Line Endings > LF rewrites the bytes and shows LF: \(item.statusText)")

        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(
            (try? item.read(0..<item.length)) == original && !item.isDirty
                && item.statusText.contains("CRLF"),
            "undo restores the bytes and the CRLF ending")

        let popUpPick = popUp.menu?.items.first { $0.title == "LF" }
        popUp.select(popUpPick)
        _ = popUp.target?.perform(popUp.action, with: popUp)
        await item.finishTextLoad()
        check(
            (try? item.read(0..<item.length)) == converted,
            "the header pop-up converts too")

        item.setMode(.hex)
        check(
            !popUp.isEnabled && !isEnabledAsMenuItem(lf, in: window),
            "the pop-up and the menu are disabled in Hex")
    }
}
