import AppKit
import TwinPanesCore

extension TextEncoding {
    /// The name Text › Encoding and the header's pop-up show.
    public var menuTitle: String { TextStatus.name(of: self) }
}

extension EditorItem {
    /// The `representedObject` of the Text › Encoding choice that goes back to detection.
    public static let automaticEncodingChoice = "automatic"
}

/// Text › Encoding and the header's encoding pop-up (D70, D73, docs/spec/editors.md#editable-text-mode): the same
/// choices, Automatic first, with the current encoding checked.
extension HexEditorViewController {
    func configureEncodingPopUp() {
        encodingPopUp.controlSize = .small
        encodingPopUp.target = self
        encodingPopUp.action = #selector(readTextAsEncoding(_:))
        encodingPopUp.setAccessibilityIdentifier("editorEncoding")
        let automatic = NSMenuItem(title: "Automatic", action: nil, keyEquivalent: "")
        automatic.representedObject = EditorItem.automaticEncodingChoice
        encodingPopUp.menu?.addItem(automatic)
        encodingPopUp.menu?.addItem(.separator())
        for encoding in TextEncoding.allCases {
            let choice = NSMenuItem(title: encoding.menuTitle, action: nil, keyEquivalent: "")
            choice.representedObject = encoding.rawValue
            encodingPopUp.menu?.addItem(choice)
        }
        syncEncodingPopUp()
    }

    @objc func readTextAsEncoding(_ sender: Any?) {
        let choice = (sender as? NSPopUpButton)?.selectedItem ?? sender as? NSMenuItem
        guard let raw = choice?.representedObject as? String else { return }
        item?.readText(as: TextEncoding(rawValue: raw))
        syncEncodingPopUp()
    }

    /// Shows the encoding the text is read in; enabled in Text only and hidden in Preview layout.
    func syncEncodingPopUp() {
        encodingPopUp.isHidden = item?.isMarkdownPreviewOnly == true
        encodingPopUp.isEnabled = item?.canReadTextAsAnotherEncoding == true
        headerRow?.reflow()
        guard let encoding = item?.textEncoding else {
            encodingPopUp.select(nil)
            return
        }
        encodingPopUp.selectItem(withTitle: encoding.menuTitle)
    }

    func isCurrentEncoding(_ menuItem: NSMenuItem) -> Bool {
        (menuItem.representedObject as? String) == item?.textEncoding?.rawValue
    }
}
