import AppKit
import EditorKit
import WorkspaceKit

/// Text › Encoding and the header's pop-up in the running app (D70, D73, docs/spec/editors.md#editable-text-mode):
/// the real menu items down the responder chain, the file left as it was.
extension SmokeTest {
    private static let encodingMenuTitle = "Encoding"
    private static let macRomanTitle = "Mac Roman"
    private static let windows1252Title = "Windows-1252"
    private static let automaticTitle = "Automatic"
    private static let encodingPopUpID = "editorEncoding"

    func readTextAsEncoding(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-encoding-\(UUID().uuidString).txt")
        // "it’s\n" in Windows-1252; Mac Roman reads the 0x92 as an i with an acute accent.
        let original = Data([0x69, 0x74, 0x92, 0x73, 0x0A])
        guard (try? original.write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the Encoding sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView),
            let menu = NSApp.mainMenu?.items.first(where: { $0.title == "Text" })?.submenu,
            let encodings = menu.items.first(where: { $0.title == Self.encodingMenuTitle })?
                .submenu,
            let macRoman = encodings.items.first(where: { $0.title == Self.macRomanTitle }),
            let windows1252 = encodings.items.first(where: { $0.title == Self.windows1252Title }),
            let automatic = encodings.items.first(where: { $0.title == Self.automaticTitle }),
            let popUp = Self.view(in: item.viewController.view, id: Self.encodingPopUpID)
                as? NSPopUpButton
        else { return check(false, "the sample opens in Text with a Text > Encoding menu") }

        let detected = "it\u{2019}s\n"
        check(
            textView.string == detected && popUp.isEnabled
                && popUp.titleOfSelectedItem == Self.windows1252Title,
            "the header shows the detected encoding: \(popUp.titleOfSelectedItem ?? "none")")
        check(
            isEnabledAsMenuItem(windows1252, in: window) && windows1252.state == .on
                && isEnabledAsMenuItem(macRoman, in: window) && macRoman.state == .off,
            "Text > Encoding is enabled and checks the current encoding")

        sendAsMenuItem(macRoman, in: window)
        await item.finishTextLoad()
        check(
            textView.string == "it\u{ED}s\n" && (try? item.read(0..<item.length)) == original
                && !item.isDirty && !item.canUndo,
            "Mac Roman reads the same bytes as other text, with no change and no undo step")
        check(
            isEnabledAsMenuItem(macRoman, in: window) && macRoman.state == .on
                && popUp.titleOfSelectedItem == Self.macRomanTitle
                && item.statusText.contains(Self.macRomanTitle),
            "the checkmark, header and status follow the pick: \(item.statusText)")

        let popUpPick = popUp.menu?.items.first { $0.title == Self.windows1252Title }
        popUp.select(popUpPick)
        _ = popUp.target?.perform(popUp.action, with: popUp)
        await item.finishTextLoad()
        check(textView.string == detected, "the header pop-up picks an encoding too")

        sendAsMenuItem(macRoman, in: window)
        await item.finishTextLoad()
        sendAsMenuItem(automatic, in: window)
        await item.finishTextLoad()
        check(
            textView.string == detected && item.statusText.contains(Self.windows1252Title),
            "Automatic goes back to detection")

        item.setMode(.hex)
        check(
            !popUp.isEnabled && !isEnabledAsMenuItem(macRoman, in: window),
            "the pop-up and the menu are disabled in Hex")
    }
}
