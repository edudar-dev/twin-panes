import AppKit
import TwinPanesCore

/// Read-only virtualized text viewer contract shared across module boundaries so
/// `BrowserKit` stays decoupled from `TextEditKit` (`docs/plans/M9b.md`, D-f).
///
/// The host loads the document and presents its `notice`; the viewer displays the text and
/// tokens unwrapped (D-c) and follows appearance changes without being shown them again.
@MainActor
public protocol VirtualTextPreviewing: AnyObject {
    /// The viewer's root view controller.
    var viewController: NSViewController { get }
    /// Replaces the displayed content with `document`, or clears the view when it is nil.
    func show(_ document: StructuredDocument?)
}

/// Creates read-only virtualized text viewers (`docs/plans/M9b.md`, D-f).
@MainActor
public protocol VirtualTextViewerFactory: AnyObject {
    /// Returns a new, empty viewer.
    func makeVirtualTextViewer() -> any VirtualTextPreviewing
}
