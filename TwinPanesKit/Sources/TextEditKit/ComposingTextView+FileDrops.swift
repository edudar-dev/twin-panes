import AppKit

/// A drag carrying files is the window's, which opens them (docs/spec/editors.md#editable-text-mode);
/// `NSTextView` would insert their paths. Its dragged types can't just leave files out: a
/// file's pasteboard shares its URL and string types with web links and text, so AppKit
/// still picks the view, which then hands the drag on.
extension ComposingTextView {
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard carriesFiles(sender) else { return super.draggingEntered(sender) }
        return windowDestination?.draggingEntered?(sender) ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard carriesFiles(sender) else { return super.draggingUpdated(sender) }
        return windowDestination?.draggingUpdated?(sender) ?? []
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard carriesFiles(sender) else { return super.prepareForDragOperation(sender) }
        return windowDestination?.prepareForDragOperation?(sender) ?? true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard carriesFiles(sender) else { return super.performDragOperation(sender) }
        return windowDestination?.performDragOperation?(sender) ?? false
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        guard let sender, carriesFiles(sender) else {
            return super.concludeDragOperation(sender)
        }
        windowDestination?.concludeDragOperation?(sender)
    }

    private var windowDestination: (any NSDraggingDestination)? {
        window as? any NSDraggingDestination
    }

    private func carriesFiles(_ info: any NSDraggingInfo) -> Bool {
        info.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }
}
