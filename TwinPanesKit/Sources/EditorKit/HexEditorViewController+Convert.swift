import AppKit
import TextEditKit

/// Text › Convert to UTF-8… (D70, docs/spec/editors.md#editable-text-mode): asks first, or says why it can't.
extension HexEditorViewController {
    @objc func convertToUTF8(_ sender: Any?) {
        guard let item, let window = view.window else { return }
        switch item.utf8ConversionOffer {
        case .unavailable:
            return
        case .refused(let message):
            let alert = NSAlert()
            alert.messageText = "This file can't be converted to UTF-8"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window)
        case .offered(let encoding):
            let alert = NSAlert()
            alert.messageText = "Convert this file to UTF-8?"
            alert.informativeText =
                "The file is read as \(TextStatus.name(of: encoding)). Converting rewrites it as "
                + "UTF-8, which can hold any character. Edit › Undo takes the conversion back."
            alert.addButton(withTitle: "Convert")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.item?.convertToUTF8() }
            }
        }
    }
}
