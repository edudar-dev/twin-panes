import AppKit

/// Temporary (PLAN.md 9): candidate fixes for the TextKit 2 reload hang, picked by
/// `TWINPANES_RELOAD_FIX` so one CI run can try each against the replayed history.
enum ReloadFix: String {
    case scrollToTop, scrollToTopAndBack, clearFirst, invalidateLayout, freshContentStorage

    static var chosen: ReloadFix? {
        ProcessInfo.processInfo.environment["TWINPANES_RELOAD_FIX"].flatMap(ReloadFix.init)
    }

    @MainActor
    func replaceText(of textView: NSTextView, with text: NSAttributedString) {
        FileHandle.standardError.write(Data("reload fix: \(rawValue)\n".utf8))
        let clipView = textView.enclosingScrollView?.contentView
        switch self {
        case .scrollToTop:
            Self.scrollToTop(clipView)
            textView.textStorage?.setAttributedString(text)
        case .scrollToTopAndBack:
            let origin = clipView?.bounds.origin
            Self.scrollToTop(clipView)
            textView.textStorage?.setAttributedString(text)
            if let origin { Self.scroll(clipView, to: origin) }
        case .clearFirst:
            textView.textStorage?.setAttributedString(NSAttributedString())
            textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
            textView.textStorage?.setAttributedString(text)
        case .invalidateLayout:
            textView.textStorage?.setAttributedString(text)
            if let layout = textView.textLayoutManager {
                layout.invalidateLayout(for: layout.documentRange)
            }
        case .freshContentStorage:
            let content = NSTextContentStorage()
            content.textStorage = NSTextStorage(attributedString: text)
            textView.textLayoutManager?.replace(content)
        }
    }

    @MainActor
    private static func scrollToTop(_ clipView: NSClipView?) {
        guard let clipView else { return }
        scroll(clipView, to: NSPoint(x: clipView.bounds.origin.x, y: 0))
    }

    @MainActor
    private static func scroll(_ clipView: NSClipView?, to origin: NSPoint) {
        guard let clipView else { return }
        clipView.scroll(to: origin)
        clipView.enclosingScrollView?.reflectScrolledClipView(clipView)
    }
}
