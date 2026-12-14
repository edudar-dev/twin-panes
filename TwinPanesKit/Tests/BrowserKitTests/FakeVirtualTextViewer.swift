import AppKit
import TwinPanesCore
import WorkspaceKit

@MainActor
final class FakeVirtualTextViewer: NSViewController, VirtualTextPreviewing {
    private(set) var document: StructuredDocument?
    private(set) var wrapping = false
    override func loadView() { view = FocusablePreview() }
    var viewController: NSViewController { self }
    func setWrapping(_ wraps: Bool) { wrapping = wraps }
    func show(_ document: StructuredDocument?, wrapping: Bool) {
        self.document = document
        self.wrapping = wrapping
    }
}

@MainActor
final class FakeVirtualTextViewerFactory: VirtualTextViewerFactory {
    func makeVirtualTextViewer() -> any VirtualTextPreviewing { FakeVirtualTextViewer() }
}

private final class FocusablePreview: NSView {
    override var acceptsFirstResponder: Bool { true }
}
