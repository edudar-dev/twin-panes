import AppKit
import TwinPanesCore

extension LineEnding {
    /// The name Text › Line Endings and the header's pop-up show.
    public var menuTitle: String {
        switch self {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .cr: "CR"
        }
    }
}

/// Text › Line Endings and the header's line-ending pop-up (D72, D73, docs/spec/editors.md#editable-text-mode):
/// the same choices, the file's current ending checked, or Mixed shown when it has several.
extension HexEditorViewController {
    private static let mixedTitle = "Mixed"

    func configureLineEndingPopUp() {
        lineEndingPopUp.controlSize = .small
        lineEndingPopUp.target = self
        lineEndingPopUp.action = #selector(convertLineEndings(_:))
        lineEndingPopUp.setAccessibilityIdentifier("editorLineEndings")
        for ending in LineEnding.allCases {
            let choice = NSMenuItem(title: ending.menuTitle, action: nil, keyEquivalent: "")
            choice.representedObject = ending.rawValue
            lineEndingPopUp.menu?.addItem(choice)
        }
        // Shown, not offered, when the text has several kinds.
        let mixed = NSMenuItem(title: Self.mixedTitle, action: nil, keyEquivalent: "")
        mixed.isHidden = true
        lineEndingPopUp.menu?.addItem(mixed)
        syncLineEndingPopUp()
    }

    @objc func convertLineEndings(_ sender: Any?) {
        let choice = (sender as? NSPopUpButton)?.selectedItem ?? sender as? NSMenuItem
        guard let raw = choice?.representedObject as? String, let ending = LineEnding(rawValue: raw)
        else { return }
        item?.convertLineEndings(to: ending)
        syncLineEndingPopUp()
    }

    /// Shows the file's line ending; enabled in Text while some conversion applies and hidden in Preview layout.
    func syncLineEndingPopUp() {
        lineEndingPopUp.isHidden = item?.isMarkdownPreviewOnly == true
        headerRow?.reflow()
        lineEndingPopUp.isEnabled =
            LineEnding.allCases.contains { item?.canConvertLineEndings(to: $0) == true }
        guard let counts = item?.textLineEndings else {
            lineEndingPopUp.select(nil)
            return
        }
        lineEndingPopUp.selectItem(
            withTitle: counts.isMixed ? Self.mixedTitle : counts.dominant.menuTitle)
    }

    /// Whether `menuItem` stands for the ending the text has (none while it is mixed).
    func isCurrentLineEnding(_ menuItem: NSMenuItem) -> Bool {
        guard let counts = item?.textLineEndings, !counts.isMixed else { return false }
        return (menuItem.representedObject as? String) == counts.dominant.rawValue
    }

    func canConvertLineEndings(_ menuItem: NSMenuItem) -> Bool {
        guard let raw = menuItem.representedObject as? String,
            let ending = LineEnding(rawValue: raw)
        else { return false }
        return item?.canConvertLineEndings(to: ending) == true
    }
}
