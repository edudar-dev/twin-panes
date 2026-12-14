import AppKit
import TextEditKit

/// Go to Line in text mode (D77, docs/spec/editors.md#in-file-find-and-replace), the text counterpart of Go to Offset.
extension EditorItem {
    /// Whether Go to Line can run: Text is shown and its text has loaded.
    var canGoToLine: Bool {
        guard mode.usesTextSurface, !isMarkdownPreviewOnly else { return false }
        if largeText != nil { return true }
        guard case .loaded = textEditor?.loadState else {
            return false
        }
        return true
    }

    /// Puts the caret where `text` (`line` or `line:column`, see `LineColumn`) says, scrolls
    /// it into view by the least distance and focuses the text view. Anything else beeps
    /// and tells the host why.
    func goToLine(typing text: String) {
        switch LineColumn.parse(text) {
        case .failure(let error):
            NSSound.beep()
            host?.showStatus("“\(text)”: \(error.message)")
        case .success(let place):
            if let largeText {
                largeText.goToLine(place)
                return
            }
            guard let textController = controller.textController,
                case .loaded(let loaded) = textController.loadState
            else { return }
            textController.endComposition()
            let textView = textController.textView
            let offset = place.offset(
                in: textView.string as NSString, lineStarts: loaded.lineStarts)
            textView.setSelectedRange(NSRange(location: offset, length: 0))
            textView.scrollRangeToVisible(textView.selectedRange)
            textView.window?.makeFirstResponder(textView)
        }
    }
}
