import AppKit
import Synchronization
import TwinPanesCore
import WorkspaceKit

/// Makes the virtualized viewers of structured documents that the app hands to modules
/// which can't import this one (D56, docs/spec/README.md#module-architecture-and-dependency-rules).
@MainActor
public final class StructuredVirtualTextViewerFactory: VirtualTextViewerFactory {
    private let editorPreferences: EditorPreferences?

    public init(editorPreferences: EditorPreferences? = nil) {
        self.editorPreferences = editorPreferences
    }

    public func makeVirtualTextViewer() -> any VirtualTextPreviewing {
        StructuredVirtualTextAdapter(
            preparationQueue: DispatchQueue(
                label: "TwinPanes.StructuredPreparation", qos: .userInitiated),
            editorPreferences: editorPreferences)
    }
}

/// The virtualized surface as a `StructuredDocument` viewer.
@MainActor
final class StructuredVirtualTextAdapter: NSViewController, VirtualTextPreviewing {
    let textView: VirtualTextView
    private let queue: DispatchQueue
    private let preparationQueue: DispatchQueue
    private let requests = ShowRequests()
    nonisolated private static let unwrappedWidth: CGFloat = 1_000_000
    private var document: StructuredDocument?
    private var wrapping = false
    private var measuredWidth: CGFloat?

    private let editorPreferences: EditorPreferences?

    init(
        queue: DispatchQueue = DispatchQueue(
            label: "TwinPanes.StructuredVirtualText", qos: .userInitiated),
        shapingQueue: DispatchQueue? = nil,
        preparationQueue: DispatchQueue? = nil,
        editorPreferences: EditorPreferences? = nil
    ) {
        self.queue = queue
        self.preparationQueue = preparationQueue ?? queue
        self.editorPreferences = editorPreferences
        textView = VirtualTextView(shapingQueue: shapingQueue)
        super.init(nibName: nil, bundle: nil)
        textView.setAccessibilityIdentifier("structuredPreviewTextView")
        textView.showsGutter = false
        textView.onTextWidthChange = { [weak self] width in self?.reflow(width) }
        applyEditorSettings(editorPreferences?.settings ?? .default)
        editorPreferences?.observe(self) { [weak self] settings in
            self?.applyEditorSettings(settings)
        }
    }

    private func applyEditorSettings(_ settings: EditorSettings) {
        let nextFont = EditorAppearance.font(for: settings)
        let fontChanged = textView.font != nextFont
        textView.font = nextFont
        textView.colors = EditorAppearance.colors(for: settings)
        if fontChanged, let document {
            prepare(document, width: availableWidth, preservingPosition: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() { view = textView }

    var viewController: NSViewController { self }

    func show(_ document: StructuredDocument?) { show(document, wrapping: false) }

    func show(_ document: StructuredDocument?, wrapping: Bool) {
        self.document = document
        self.wrapping = wrapping
        measuredWidth = nil
        textView.wraps = wrapping
        textView.content = nil
        guard let document else { _ = requests.next(); return }
        prepare(document, width: availableWidth, preservingPosition: false)
    }

    func setWrapping(_ wraps: Bool) {
        guard wrapping != wraps else { return }
        wrapping = wraps
        guard let document else {
            textView.wraps = wraps
            return
        }
        prepare(document, width: availableWidth, preservingPosition: true)
    }

    private var availableWidth: CGFloat {
        max(1, textView.viewportWidth - textView.inset.left - textView.inset.right)
    }

    private func reflow(_ width: CGFloat) {
        guard wrapping, let document, width != measuredWidth else { return }
        prepare(document, width: width, preservingPosition: true)
    }

    private func prepare(_ document: StructuredDocument, width: CGFloat, preservingPosition: Bool) {
        measuredWidth = width
        let request = requests.next()
        let font = ImmutableFont(textView.font)
        let wrapping = wrapping
        let display: @MainActor @Sendable (WrappedStructuredTextContent) -> Void = {
            [weak self] prepared in
            guard let self, requests.isLatest(request) else { return }
            let step = StepTiming.start("show structured text")
            defer { step?.end() }
            textView.copyLimit = UInt64(prepared.extent.textBytes.count)
            if preservingPosition, textView.content != nil {
                textView.replaceContentPreservingPosition(prepared, wrapping: wrapping)
            } else {
                textView.wraps = wrapping
                textView.content = prepared
            }
        }
        preparationQueue.async { [requests, queue] in
            guard requests.isLatest(request) else { return }
            do {
                let index = try WrappedTextIndex(
                    text: document.text, font: font.value,
                    width: wrapping ? width : Self.unwrappedWidth
                ) { !requests.isLatest(request) }
                let prepared = WrappedStructuredTextContent(document, index: index, queue: queue)
                DispatchQueue.main.async { MainActor.assumeIsolated { display(prepared) } }
            } catch is CancellationError {
                return
            } catch {
                assertionFailure("indexing a document in memory failed: \(error)")
            }
        }
    }
}

private struct ImmutableFont: @unchecked Sendable {
    let value: NSFont
    init(_ value: NSFont) { self.value = value }
}

private final class ShowRequests: Sendable {
    private let latest = Mutex<UInt64>(0)

    func next() -> UInt64 {
        latest.withLock {
            $0 += 1
            return $0
        }
    }

    func isLatest(_ request: UInt64) -> Bool { latest.withLock { $0 == request } }
}
