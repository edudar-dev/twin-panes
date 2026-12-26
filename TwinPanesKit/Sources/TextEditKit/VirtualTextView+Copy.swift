import AppKit

/// Why Copy put nothing on the pasteboard.
public enum VirtualTextCopyRefusal: Equatable, Sendable {
    case tooLarge(selectedBytes: UInt64, limit: UInt64)
    case failed(message: String)
}

/// Copy (D77, docs/spec/editors.md#read-only-large-text-viewer), read and decoded by the content in the background.
extension VirtualTextView: NSMenuItemValidation {
    /// The most source bytes Copy takes, as Hex's does (D66). A larger selection is refused
    /// whole, never cut short.
    static let maxCopyBytes: UInt64 = 16 * 1024 * 1024

    @objc func copy(_ sender: Any?) {
        let range = selection.range
        guard !range.isEmpty, let content else { return }
        // Even a refused Copy is the user's latest: an older one must not land after it.
        latestCopy += 1
        let size = range.upperBound - range.lowerBound
        guard size <= copyLimit else {
            return refuseCopy(.tooLarge(selectedBytes: size, limit: copyLimit))
        }
        let request = latestCopy
        // Taken now: the view may have left its window by the time the text is read.
        let pasteboard = pasteboard
        content.copyText(of: range) { [weak self] result in
            guard let self, request == latestCopy else { return }
            switch result {
            case .success(let text):
                pasteboard.clearContents()
                if !pasteboard.setString(text, forType: .string) {
                    refuseCopy(.failed(message: "Could not write the selection to the clipboard"))
                }
            case .failure(let error):
                refuseCopy(.failed(message: error.localizedDescription))
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(copy(_:)) || !selection.isCaret
    }

    private func refuseCopy(_ refusal: VirtualTextCopyRefusal) {
        NSSound.beep()
        onCopyRefusal?(refusal)
    }
}
