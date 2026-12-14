import AppKit
import EditorKit
import WorkspaceKit

/// File-drop routing check (docs/spec/editors.md#editable-text-mode): dropping a file on the text view inserts
/// nothing and opens the file as a drop on the window does.
extension SmokeTest {
    func droppingAFileOnText(
        _ check: (Bool, String) -> Void, textView: NSTextView, window: NSWindow
    ) async {
        let dropped = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-dropped-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: dropped) }
        guard (try? Data("dropped\n".utf8).write(to: dropped)) != nil else {
            return check(false, "write a file to drop")
        }
        let pasteboard = NSPasteboard(name: .init("smoke-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([dropped as NSURL])
        let centre = textView.convert(
            NSPoint(x: textView.visibleRect.midX, y: textView.visibleRect.midY), to: nil)
        // AppKit's choice: the deepest view under the pointer registered for a type on the
        // pasteboard, else the window.
        var view = window.contentView?.hitTest(centre)
        while let candidate = view,
            pasteboard.availableType(from: candidate.registeredDraggedTypes) == nil
        { view = candidate.superview }
        // Or the check would pass without the view ever seeing the drag.
        check(view === textView, "AppKit hands a file dragged over Text to the text view")
        let destination: NSDraggingDestination? = view ?? (window as? NSDraggingDestination)
        let drop = StandInDraggingInfo(pasteboard: pasteboard)
        drop.draggingLocation = centre
        let before = textView.string
        _ = destination?.draggingEntered?(drop)
        _ = destination?.draggingUpdated?(drop)
        if destination?.prepareForDragOperation?(drop) ?? true {
            _ = destination?.performDragOperation?(drop)
            destination?.concludeDragOperation?(drop)
        }
        await settle()
        let opened = app.workspace.allItems.compactMap { $0 as? EditorItem }
            .first { $0.url.lastPathComponent == dropped.lastPathComponent }
        check(
            textView.string == before && opened != nil,
            "a file dropped on the text view opens instead of inserting: opened "
                + "\(opened != nil), text \(String(reflecting: textView.string))")
        if let opened {
            opened.willClose()
            app.controller(containing: opened.id)?.layout.remove(opened.id)
        }
    }
}
