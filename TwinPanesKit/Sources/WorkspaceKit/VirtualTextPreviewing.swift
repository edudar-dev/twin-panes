import AppKit
import TwinPanesCore

/// Read-only virtualized text viewer contract shared across module boundaries so
/// `BrowserKit` stays decoupled from `TextEditKit` (D56,
/// docs/spec/README.md#module-architecture-and-dependency-rules).
///
/// The host loads the document and presents its `notice`; the viewer displays the text and
/// tokens with the requested wrapping and follows appearance changes without reloading.
@MainActor
public protocol VirtualTextPreviewing: AnyObject {
    /// The viewer's root view controller.
    var viewController: NSViewController { get }
    /// Per-viewer zoom factor applied on top of `EditorSettings`.
    var zoom: ViewerZoom { get set }
    /// Replaces the content, or clears it for nil; wrapping tracks the viewport width.
    func show(_ document: StructuredDocument?, wrapping: Bool)
    /// Replaces the content of a followed file. A view at the end of the text, or any view
    /// when `jumping`, shows the new end; one scrolled away keeps what it shows until it is
    /// scrolled back to the end.
    func follow(_ document: StructuredDocument, jumping: Bool)
    /// Changes wrapping in place, preserving the current selection and visible byte.
    func setWrapping(_ wraps: Bool)
}

/// Creates read-only virtualized text viewers (D56).
@MainActor
public protocol VirtualTextViewerFactory: AnyObject {
    /// Returns a new, empty viewer.
    func makeVirtualTextViewer() -> any VirtualTextPreviewing
}
