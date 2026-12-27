import AppKit
import Synchronization
import TwinPanesCore
import WorkspaceKit

/// Read-only, syntax-colored text view for structured and plain-text Quick View files
/// (D61, docs/spec/browser.md#preview-pane-and-quick-view). Loads off the main actor and drops stale results by generation.
@MainActor
final class StructuredTextViewController: NSViewController {
    private static let loadQueue = DispatchQueue(
        label: "com.twinpanes.quickView.structured", qos: .userInitiated)
    private let noticeBox = NSBox()
    private let noticeLabel = NSTextField(labelWithString: "")

    let viewer: any VirtualTextPreviewing
    private let loadingQueue: DispatchQueue
    private let loadDocument: @Sendable (URL, StructuredFormat?, Bool) throws -> StructuredDocument
    nonisolated private let generation = Mutex<UInt64>(0)
    private var currentDocument: StructuredDocument?
    private var currentScope: SecurityScope?
    private(set) var wraps = false
    /// The file `follow(_:scope:)` keeps reading; nil while a document is shown once.
    private(set) var followedURL: URL?
    /// The file whose text the viewer holds, followed or not.
    private var shownURL: URL?
    /// The next text read is to be shown from its end.
    private var isJumpPending = false
    private var isReadingTail = false
    private var changedWhileReading = false
    /// Reads a followed file's end; a test stands in for it.
    var loadTail: @Sendable (URL) throws -> StructuredDocument = {
        try StructuredPreviewLoader.loadTail(url: $0)
    }

    /// Called on the main actor after each load whose result was applied (success or error).
    var onLoadFinished: (() -> Void)?

    var displayedText: String { currentDocument?.text ?? "" }
    var displayedNotice: String? { noticeBox.isHidden ? nil : noticeLabel.stringValue }

    convenience init(viewer: any VirtualTextPreviewing) {
        self.init(viewer: viewer, loadQueue: Self.loadQueue) { url, format, pretty in
            try StructuredPreviewLoader.load(url: url, format: format, pretty: pretty)
        }
    }

    /// Injects a serial queue and synchronous loader for deterministic cancellation tests.
    init(
        viewer: any VirtualTextPreviewing, loadQueue: DispatchQueue,
        loadDocument:
            @escaping @Sendable (URL, StructuredFormat?, Bool) throws -> StructuredDocument
    ) {
        self.viewer = viewer
        self.loadingQueue = loadQueue
        self.loadDocument = loadDocument
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        configureNotice()
        let child = viewer.viewController
        addChild(child)
        let content = child.view
        let stack = NSStackView(views: [noticeBox, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.detachesHiddenViews = true
        for subview in [noticeBox, content] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            subview.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        view = stack
    }

    func setWrapping(_ wraps: Bool) {
        self.wraps = wraps
        viewer.setWrapping(wraps)
    }

    var zoom: ViewerZoom {
        get { viewer.zoom }
        set { viewer.zoom = newValue }
    }

    /// Loads a new document, superseding any in-flight load.
    func show(
        _ url: URL?, format: StructuredFormat?, pretty: Bool, scope: SecurityScope?,
        wrapping: Bool? = nil
    ) {
        wraps = wrapping ?? !pretty
        followedURL = nil
        shownURL = url
        isReadingTail = false
        let expected = generation.withLock {
            $0 &+= 1
            return $0
        }
        guard let url else {
            currentDocument = nil
            currentScope = nil
            render(nil)
            setNotice(nil)
            return
        }
        currentScope = scope
        currentDocument = nil
        render(nil)
        setNotice(nil)
        let loadDocument = loadDocument
        loadingQueue.async { [weak self] in
            guard self?.generation.withLock({ $0 }) == expected else { return }
            let result = withExtendedLifetime(scope) {
                Result {
                    try loadDocument(url, format, pretty)
                }
            }
            guard self?.generation.withLock({ $0 }) == expected else { return }
            Task { @MainActor [weak self] in
                self?.finishLoad(result, generation: expected)
            }
        }
    }

    /// Shows the end of `url` and keeps it: the first call for a file jumps to the end,
    /// later ones read it again, keeping what is on screen until the new text is ready.
    func follow(_ url: URL, scope: SecurityScope?, wrapping: Bool?) {
        currentScope = scope
        // Only Text mode is followed, so its default applies.
        wraps = wrapping ?? true
        guard followedURL != url else { return readTail() }
        generation.withLock { $0 &+= 1 }
        followedURL = url
        isReadingTail = false
        isJumpPending = true
        if shownURL != url {
            shownURL = url
            currentDocument = nil
            render(nil)
        }
        setNotice(nil)
        viewer.setWrapping(wraps)
        readTail()
    }

    /// The followed file changed.
    func refreshFollowed() {
        readTail()
    }

    /// One read at a time: a file written faster than it is read must still be shown.
    private func readTail() {
        guard let url = followedURL else { return }
        guard !isReadingTail else { return changedWhileReading = true }
        isReadingTail = true
        changedWhileReading = false
        let expected = generation.withLock { $0 }
        let (loadTail, scope) = (loadTail, currentScope)
        loadingQueue.async { [weak self] in
            guard self?.generation.withLock({ $0 }) == expected else { return }
            let result = withExtendedLifetime(scope) { Result { try loadTail(url) } }
            Task { @MainActor [weak self] in
                self?.finishTail(result, generation: expected)
            }
        }
    }

    private func finishTail(_ result: Result<StructuredDocument, any Error>, generation: UInt64) {
        guard generation == self.generation.withLock({ $0 }) else { return }
        isReadingTail = false
        switch result {
        case .success(let document):
            currentDocument = document
            viewer.follow(document, jumping: isJumpPending)
            isJumpPending = false
            setNotice(document.notice)
        case .failure(let error):
            // The text read last stays; a rotated file comes back.
            setNotice("Couldn't read this file: \(error.localizedDescription)")
        }
        onLoadFinished?()
        if changedWhileReading { readTail() }
    }

    private func finishLoad(_ result: Result<StructuredDocument, any Error>, generation: UInt64) {
        guard generation == self.generation.withLock({ $0 }) else { return }
        let step = StepTiming.start("finish structured load")
        defer { step?.end() }
        switch result {
        case .success(let document):
            currentDocument = document
            render(document)
            setNotice(document.notice)
        case .failure(let error):
            currentDocument = nil
            render(nil)
            setNotice("Couldn't read this file: \(error.localizedDescription)")
        }
        onLoadFinished?()
    }

    private func render(_ document: StructuredDocument?) {
        viewer.show(document, wrapping: wraps)
    }

    private func setNotice(_ notice: String?) {
        noticeLabel.stringValue = notice ?? ""
        noticeBox.isHidden = notice == nil
    }

    private func configureNotice() {
        noticeLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        noticeLabel.textColor = .secondaryLabelColor
        noticeLabel.lineBreakMode = .byTruncatingTail
        // A long notice truncates rather than hold the panel wide.
        noticeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        noticeLabel.translatesAutoresizingMaskIntoConstraints = false
        noticeLabel.setAccessibilityIdentifier("structuredPreviewNotice")
        noticeBox.boxType = .custom
        noticeBox.borderWidth = 0
        noticeBox.fillColor = NSColor.systemYellow.withAlphaComponent(0.15)
        noticeBox.contentViewMargins = .zero
        noticeBox.isHidden = true
        noticeBox.addSubview(noticeLabel)
        NSLayoutConstraint.activate([
            noticeLabel.topAnchor.constraint(equalTo: noticeBox.topAnchor, constant: 4),
            noticeLabel.bottomAnchor.constraint(equalTo: noticeBox.bottomAnchor, constant: -4),
            noticeLabel.leadingAnchor.constraint(equalTo: noticeBox.leadingAnchor, constant: 10),
            noticeLabel.trailingAnchor.constraint(equalTo: noticeBox.trailingAnchor, constant: -10),
        ])
    }

}
