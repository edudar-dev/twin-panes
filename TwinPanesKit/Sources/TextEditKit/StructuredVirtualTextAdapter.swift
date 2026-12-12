import AppKit
import Synchronization
import TwinPanesCore
import WorkspaceKit

/// Makes the virtualized viewers of structured documents that the app hands to modules
/// which can't import this one (`docs/plans/M9b.md`, D-f).
@MainActor
public final class StructuredVirtualTextViewerFactory: VirtualTextViewerFactory {
    public init() {}

    public func makeVirtualTextViewer() -> any VirtualTextPreviewing {
        StructuredVirtualTextAdapter(
            preparationQueue: DispatchQueue(
                label: "TwinPanes.StructuredPreparation", qos: .userInitiated))
    }
}

/// The virtualized surface as a `StructuredDocument` viewer.
@MainActor
final class StructuredVirtualTextAdapter: NSViewController, VirtualTextPreviewing {
    let textView: VirtualTextView
    private let queue: DispatchQueue
    private let preparationQueue: DispatchQueue
    private let requests = ShowRequests()
    private var document: StructuredDocument?
    private var wrapping = false
    private var measuredWidth: CGFloat?

    init(
        queue: DispatchQueue = DispatchQueue(
            label: "TwinPanes.StructuredVirtualText", qos: .userInitiated),
        shapingQueue: DispatchQueue? = nil,
        preparationQueue: DispatchQueue? = nil
    ) {
        self.queue = queue
        self.preparationQueue = preparationQueue ?? queue
        textView = VirtualTextView(shapingQueue: shapingQueue)
        super.init(nibName: nil, bundle: nil)
        textView.showsGutter = false
        textView.onTextWidthChange = { [weak self] width in self?.reflow(width) }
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
        let width = max(1, textView.viewportWidth - textView.inset.left - textView.inset.right)
        prepare(document, width: width, preservingPosition: false)
    }

    private func reflow(_ width: CGFloat) {
        guard wrapping, let document, width != measuredWidth else { return }
        prepare(document, width: width, preservingPosition: true)
    }

    private func prepare(_ document: StructuredDocument, width: CGFloat, preservingPosition: Bool) {
        measuredWidth = width
        let request = requests.next()
        let font = ImmutableFont(VirtualTextView.font)
        let wrapping = wrapping
        let display: @MainActor @Sendable (PreparedContent) -> Void = { [weak self] prepared in
            guard let self, requests.isLatest(request) else { return }
            if preservingPosition, textView.content != nil {
                textView.replaceContentPreservingPosition(prepared.content)
            } else {
                textView.content = prepared.content
            }
        }
        preparationQueue.async { [requests, queue] in
            guard requests.isLatest(request) else { return }
            do {
                let prepared: PreparedContent
                if wrapping {
                    let index = try WrappedTextIndex(
                        text: document.text, font: font.value, width: width
                    ) {
                        !requests.isLatest(request)
                    }
                    prepared = .wrapped(
                        WrappedStructuredTextContent(document, index: index, queue: queue))
                } else {
                    prepared = .unwrapped(try StructuredVirtualTextContent(document, queue: queue))
                }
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

private enum PreparedContent: Sendable {
    case wrapped(WrappedStructuredTextContent)
    case unwrapped(StructuredVirtualTextContent)

    @MainActor var content: any VirtualTextContent {
        switch self {
        case .wrapped(let content): content
        case .unwrapped(let content): content
        }
    }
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
