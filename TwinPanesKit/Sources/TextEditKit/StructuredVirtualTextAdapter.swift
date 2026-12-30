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
    /// The document on screen, or the initial preview while it is being prepared.
    private var document: StructuredDocument?
    private var wrapping = false
    private var measuredWidth: CGFloat?
    /// A layout change still needs to reach the visible document if a tail is held.
    private var needsReflow = false
    /// The latest tail until it reaches the screen, including while it is being prepared.
    private var held: StructuredDocument?
    private var hasFollowedBaseline = false
    private var isFollowed = false {
        didSet {
            textView.showsFollowTail = isFollowed
            if !isFollowed { textView.newRows.reset() }
            showScrollToEnd()
        }
    }
    /// Set by `follow` and by scrolling, never by a resize or by the text moving.
    private var followsEnd = false {
        didSet {
            textView.keepsTextEnd = followsEnd
            showScrollToEnd()
        }
    }

    /// The user has moved the view and `followsEnd` has not caught up, which waits a turn
    /// for the view to move. What arrives meanwhile looks first, so it can't pull it back.
    private var isNavigationUnseen = false

    private(set) lazy var scrollToEndButton = ScrollToEndButton.install(in: view) {
        [weak self] in self?.resumeFollowing()
    }

    /// Where newly prepared content is shown.
    private enum Placement { case start, kept, end }

    private let editorPreferences: EditorPreferences?
    var zoom: ViewerZoom = .actualSize {
        didSet {
            guard zoom != oldValue else { return }
            applyEditorSettings(editorPreferences?.settings ?? .default)
        }
    }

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
        // A paused view that a resize leaves showing the end is at the end.
        textView.onResize = { [weak self] in
            if self?.textView.isAtTextEnd == true { self?.trackEnd() }
        }
        // Looked at on the next turn, once the view has moved.
        textView.onUserNavigation = { [weak self] in
            self?.isNavigationUnseen = true
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lookAtNavigation() } }
        }
        applyEditorSettings(editorPreferences?.settings ?? .default)
        editorPreferences?.observe(self) { [weak self] settings in
            self?.applyEditorSettings(settings)
        }
    }

    private func applyEditorSettings(_ settings: EditorSettings) {
        let nextFont = EditorAppearance.font(for: settings, zoom: zoom)
        let fontChanged = textView.font != nextFont
        textView.font = nextFont
        textView.colors = EditorAppearance.colors(for: settings)
        if fontChanged { reflowDocument(width: availableWidth) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() { view = textView }

    var viewController: NSViewController { self }

    func show(_ document: StructuredDocument?) { show(document, wrapping: false) }

    func show(_ document: StructuredDocument?, wrapping: Bool) {
        self.document = document
        held = nil
        hasFollowedBaseline = false
        isFollowed = false
        followsEnd = false
        self.wrapping = wrapping
        measuredWidth = nil
        needsReflow = false
        textView.wraps = wrapping
        textView.content = nil
        guard let document else { _ = requests.next(); return }
        prepare(document, width: availableWidth, placement: .start)
    }

    func follow(_ document: StructuredDocument, jumping: Bool) {
        lookAtNavigation()
        isFollowed = true
        if jumping { followsEnd = true }
        held = document
        guard followsEnd else { return }
        prepare(document, width: availableWidth, placement: .end)
    }

    private func showScrollToEnd() {
        scrollToEndButton.isHidden = !isFollowed || followsEnd
    }

    private func resumeFollowing() {
        followsEnd = true
        textView.scrollToTextEnd()
        if let held { follow(held, jumping: true) }
    }

    private func lookAtNavigation() {
        guard isNavigationUnseen else { return }
        isNavigationUnseen = false
        trackEnd()
    }

    private func trackEnd() {
        guard isFollowed else { return }
        followsEnd = textView.isAtTextEnd
        if followsEnd, let held { follow(held, jumping: true) }
    }

    func setWrapping(_ wraps: Bool) {
        guard wrapping != wraps else { return }
        wrapping = wraps
        guard document != nil || held != nil else {
            textView.wraps = wraps
            return
        }
        reflowDocument(width: availableWidth)
    }

    private var availableWidth: CGFloat {
        max(1, textView.viewportWidth - textView.inset.left - textView.inset.right)
    }

    private func reflow(_ width: CGFloat) {
        guard wrapping, width != measuredWidth else { return }
        reflowDocument(width: width)
    }

    private func reflowDocument(width: CGFloat) {
        // A paused view lays out the text on screen. Resuming supersedes this request.
        guard let target = followsEnd ? held ?? document : document else { return }
        needsReflow = true
        prepare(target, width: width, placement: followsEnd ? .end : .kept)
    }

    private func markNewRows(of document: StructuredDocument, after previous: StructuredDocument?) {
        // The same text again is only laid out afresh.
        guard isFollowed, let previous, previous.text != document.text else { return }
        let newRows = textView.newRows
        guard
            let continued = TailContinuation(
                of: previous.text, in: document.text, maySlide: document.isTruncated)
        else { return newRows.reset() }
        // Two bytes to a unit: see `StructuredVirtualTextContent`.
        newRows.dropFirst(UInt64(continued.dropped) * 2)
        newRows.append(
            UInt64(continued.appended.lowerBound) * 2..<UInt64(continued.appended.upperBound) * 2)
    }

    private func prepare(_ document: StructuredDocument, width: CGFloat, placement: Placement) {
        measuredWidth = width
        let request = requests.next()
        let font = ImmutableFont(textView.font)
        let wrapping = wrapping
        let requestedTop = textView.viewport?.topByte
        let display: @MainActor @Sendable (WrappedStructuredTextContent) -> Void = {
            [weak self] prepared in
            guard let self else { return }
            // May ask for newer text, which supersedes this.
            lookAtNavigation()
            guard requests.isLatest(request) else { return }
            let step = StepTiming.start("show structured text")
            defer { step?.end() }
            // Moving away while this was prepared keeps the place; a view not moved jumps.
            let jumps =
                placement == .end && (followsEnd || textView.viewport?.topByte == requestedTop)
            let previous = textView.content == nil ? nil : self.document
            if placement == .end, !jumps, let previous {
                // Replacing unchanged content would lose a partial row's scroll offset.
                if needsReflow { prepare(previous, width: width, placement: .kept) }
                return
            }
            if isFollowed, let previous, !document.text.utf8.starts(with: previous.text.utf8) {
                textView.select(0..<0)
            }
            self.document = document
            needsReflow = false
            textView.copyLimit = UInt64(prepared.extent.textBytes.count)
            if placement != .start, textView.content != nil {
                textView.replaceContentPreservingPosition(prepared, wrapping: wrapping)
            } else {
                textView.wraps = wrapping
                textView.content = prepared
            }
            if hasFollowedBaseline { markNewRows(of: document, after: previous) }
            if jumps {
                // Navigation without movement can pause a newer read during the first jump.
                if held == document { held = nil }
                hasFollowedBaseline = true
                followsEnd = true
                textView.scrollToTextEnd()
                if let held { follow(held, jumping: false) }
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
