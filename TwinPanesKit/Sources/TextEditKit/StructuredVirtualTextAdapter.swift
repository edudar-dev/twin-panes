import AppKit
import Synchronization
import TwinPanesCore
import WorkspaceKit

/// Makes the virtualized viewers of structured documents that the app hands to modules
/// which can't import this one (D56, docs/spec/README.md#module-architecture-and-dependency-rules).
@MainActor
public final class StructuredVirtualTextViewerFactory: VirtualTextViewerFactory {
    public init() {}

    public func makeVirtualTextViewer() -> any VirtualTextPreviewing {
        StructuredVirtualTextAdapter()
    }
}

/// The virtualized surface as a `StructuredDocument` viewer.
@MainActor
final class StructuredVirtualTextAdapter: NSViewController, VirtualTextPreviewing {
    let textView: VirtualTextView
    private let queue: DispatchQueue
    private let requests = ShowRequests()

    /// `queue` is serial and prepares documents and their rows; tests pass their own, and
    /// one to shape on.
    init(
        queue: DispatchQueue = DispatchQueue(
            label: "TwinPanes.StructuredVirtualText", qos: .userInitiated),
        shapingQueue: DispatchQueue? = nil
    ) {
        self.queue = queue
        textView = VirtualTextView(shapingQueue: shapingQueue)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() { view = textView }

    var viewController: NSViewController { self }

    /// The surface is blank until `document` is indexed, off the main actor. A later call
    /// supersedes an earlier one.
    func show(_ document: StructuredDocument?) {
        let request = requests.next()
        textView.content = nil
        guard let document else { return }
        // Only the main actor loads `self`, so it is never released on the queue.
        let display: @MainActor @Sendable (StructuredVirtualTextContent) -> Void = {
            [weak self] content in
            guard let self, requests.isLatest(request) else { return }
            textView.content = content
        }
        queue.async { [requests, queue] in
            // Documents passed over while another was being prepared are not indexed.
            guard requests.isLatest(request) else { return }
            do {
                let content = try StructuredVirtualTextContent(document, queue: queue)
                DispatchQueue.main.async { MainActor.assumeIsolated { display(content) } }
            } catch {
                // Nothing to report to the user: reading text held in memory can't fail.
                assertionFailure("indexing a document in memory failed: \(error)")
            }
        }
    }
}

/// Numbers the calls to `show`, so that the queue and the main actor can both tell whether
/// one has been superseded.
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
