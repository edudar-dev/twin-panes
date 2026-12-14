import AppKit
import Foundation
import Testing

@testable import TextEditKit

/// Files dragged onto the text view are the window's to open; text and web links stay the
/// view's (docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeFileDropTests {
    private static let windowSize = NSSize(width: 400, height: 300)
    private static let original = "ab"

    let controller = TextModeViewController()
    let window = DropRecordingWindow(
        contentRect: NSRect(origin: .zero, size: windowSize),
        styleMask: [.titled], backing: .buffered, defer: false)
    let pasteboard = NSPasteboard.withUniqueName()
    private var textView: NSTextView { controller.textView }

    enum FileDrag: CaseIterable {
        case oneFile, fileWithItsName, twoFiles

        var urls: [URL] {
            let names = self == .twoFiles ? ["first.txt", "second.txt"] : ["first.txt"]
            return names.map { URL(fileURLWithPath: "/nonexistent/\($0)") }
        }

        @MainActor func write(to pasteboard: NSPasteboard) {
            pasteboard.clearContents()
            guard self == .fileWithItsName else {
                pasteboard.writeObjects(urls.map { $0 as NSURL })
                return
            }
            // As Finder drags: the URL and, on the same item, a string.
            let item = NSPasteboardItem()
            item.setString(urls[0].absoluteString, forType: .fileURL)
            item.setString(urls[0].lastPathComponent, forType: .string)
            pasteboard.writeObjects([item])
        }
    }

    init() async {
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(Self.windowSize)
        controller.canEdit = true
        controller.onEdit = { _ in true }
        await controller.load(InMemoryFile(data: Data(Self.original.utf8)))
        window.layoutIfNeeded()
        textView.setSelectedRange(NSRange(location: Self.original.utf16.count, length: 0))
    }

    private func drag() -> StandInDrag {
        let centre = NSPoint(x: textView.visibleRect.midX, y: textView.visibleRect.midY)
        return StandInDrag(
            pasteboard: pasteboard, window: window, location: textView.convert(centre, to: nil))
    }

    @Test(arguments: FileDrag.allCases)
    func aFileDragOffersWhatTheWindowOffers(_ kind: FileDrag) {
        defer { pasteboard.releaseGlobally() }
        kind.write(to: pasteboard)
        let info = drag()
        #expect(textView.draggingEntered(info) == DropRecordingWindow.offered)
        #expect(textView.draggingUpdated(info) == DropRecordingWindow.offered)
    }

    @Test(arguments: FileDrag.allCases)
    func aDroppedFileGoesToTheWindowAndInsertsNothing(_ kind: FileDrag) {
        defer { pasteboard.releaseGlobally() }
        kind.write(to: pasteboard)
        let info = drag()
        _ = textView.draggingEntered(info)
        #expect(textView.prepareForDragOperation(info))
        #expect(textView.performDragOperation(info))
        textView.concludeDragOperation(info)
        #expect(window.droppedFiles.map(\.path) == kind.urls.map(\.path))
        #expect(textView.string == Self.original)
    }

    @Test func aDroppedStringIsInsertedByTheView() {
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("PQ", forType: .string)
        dropOnTheView()
        #expect(textView.string.contains("PQ"))
        #expect(window.dragsReceived == 0)
    }

    @Test func aDroppedWebLinkIsInsertedByTheView() throws {
        defer { pasteboard.releaseGlobally() }
        let link = try #require(URL(string: "https://example.com/page"))
        pasteboard.clearContents()
        pasteboard.writeObjects([link as NSURL])
        dropOnTheView()
        #expect(textView.string.contains(link.absoluteString))
        #expect(window.dragsReceived == 0)
    }

    private func dropOnTheView() {
        let info = drag()
        _ = textView.draggingEntered(info)
        _ = textView.draggingUpdated(info)
        if textView.prepareForDragOperation(info), textView.performDragOperation(info) {
            textView.concludeDragOperation(info)
        }
    }
}

/// A window that takes drops, as the main window does.
final class DropRecordingWindow: NSWindow, NSDraggingDestination {
    static let offered = NSDragOperation.generic
    private(set) var dragsReceived = 0
    private(set) var droppedFiles: [URL] = []

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragsReceived += 1
        return Self.offered
    }

    func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { Self.offered }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragsReceived += 1
        droppedFiles =
            sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        return true
    }
}

/// What AppKit hands a drop destination, for a drop a test makes itself.
// AppKit's protocol isn't isolated, but AppKit only uses it on the main actor.
@MainActor
private final class StandInDrag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint

    init(pasteboard: NSPasteboard, window: NSWindow, location: NSPoint) {
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
        draggingLocation = location
    }

    var draggingSourceOperationMask: NSDragOperation { [.generic, .copy, .move] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
        classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
