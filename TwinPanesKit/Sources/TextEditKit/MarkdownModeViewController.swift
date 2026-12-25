import AppKit
import TwinPanesCore

/// Hosts `TextModeViewController` beside a lazy `MarkdownPreviewView` in an `NSSplitView`
/// for recognized Markdown files (`Source | Split | Preview`, D-d, D-e, docs/spec/editors.md).
@MainActor
public final class MarkdownModeViewController: NSViewController, NSSplitViewDelegate {
    public static let defaultSplitFraction = 0.5
    /// The editor's share of the Split layout, kept so neither pane can be dragged shut.
    private static let splitFractionRange = 0.15...0.85

    /// `fraction` limited to the range the Split layout allows.
    public static func clampedSplitFraction(_ fraction: Double) -> Double {
        min(max(fraction, splitFractionRange.lowerBound), splitFractionRange.upperBound)
    }

    public let textController: TextModeViewController
    public private(set) var previewView: MarkdownPreviewView?
    public private(set) var layout: MarkdownLayout = .source
    public private(set) var lastPreviewLayout: MarkdownLayout = .split
    public var splitFraction: Double = defaultSplitFraction {
        didSet {
            let clamped = Self.clampedSplitFraction(splitFraction)
            if clamped != splitFraction { splitFraction = clamped }
            if !isRecordingSplitFraction {
                needsSplitPosition = true
                applySplitPositionIfNeeded()
            }
        }
    }

    public var onLayoutChange: (@MainActor (MarkdownLayout) -> Void)?
    /// Called on the main actor just before the preview becomes visible, so the host can hand
    /// over the folder access that is current at that moment through `updateDocumentLocation`.
    public var onWillShowPreview: (@MainActor () -> Void)?
    public var onSplitFractionChange: (@MainActor (Double) -> Void)?
    public var onOpenExternalURL: (@MainActor (URL) -> Void)? {
        didSet { previewView?.onOpenExternalURL = onOpenExternalURL }
    }
    public var onOpenRelativeLink: (@MainActor (String) -> Void)? {
        didSet { previewView?.onOpenRelativeLink = onOpenRelativeLink }
    }
    public var onRequestFolderGrant: (@MainActor () -> Void)? {
        didSet { previewView?.onRequestFolderGrant = onRequestFolderGrant }
    }
    public var hasParentFolderGrant: (@MainActor () -> Bool)? {
        didSet { previewView?.hasParentFolderGrant = hasParentFolderGrant }
    }
    public var theme: AppTheme = .system {
        didSet { previewView?.theme = theme }
    }
    public var previewZoom: ViewerZoom = .actualSize {
        didSet { previewView?.zoom = previewZoom }
    }
    /// Whether the Markdown preview half currently owns zoom/focus actions.
    public var isPreviewFocused: Bool {
        if layout == .preview { return true }
        guard layout == .split, let previewView,
            let responder = viewIfLoaded?.window?.firstResponder as? NSView
        else { return false }
        return responder.isDescendant(of: previewView)
    }

    private var parentFolder: URL
    private var grantAccess: @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?)
    private let splitView = NSSplitView()
    /// The app's spare preview web view; set before the view loads.
    public var webViewSpare: MarkdownWebViewSpare?
    /// Building a web view takes the main thread for a moment, so the text reaches the screen
    /// first.
    private static let spareDelay: Duration = .milliseconds(200)
    /// The pending readying of the spare.
    private(set) var spareTask: Task<Void, Never>?
    private var isAdjustingSplit = false
    private var isRecordingSplitFraction = false
    private var needsSplitPosition = false
    private var isSyncingFromPreview = false
    private var isChangingLayout = false
    /// Hiding the source can invalidate TextKit's estimated heights above the viewport.
    private var sourcePositionBeforePreview: Double?

    public init(
        textController: TextModeViewController,
        parentFolder: URL,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?) = { _ in
            (false, nil)
        }
    ) {
        self.textController = textController
        self.parentFolder = parentFolder
        self.grantAccess = grantAccess
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func loadView() {
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        addChild(textController)
        splitView.addArrangedSubview(textController.view)
        view = splitView
        wireSourceScrollSync()
        applyLayoutVisibility()
    }

    public var preferredFocusView: NSView {
        if layout == .preview, let previewView { return previewView }
        return textController.textView
    }

    public func updateDocumentLocation(
        parentFolder: URL,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?)
    ) {
        self.parentFolder = parentFolder
        self.grantAccess = grantAccess
        previewView?.updateDocumentLocation(parentFolder: parentFolder, grantAccess: grantAccess)
    }

    public func setLayout(_ newLayout: MarkdownLayout) {
        guard newLayout != layout else { return }
        isChangingLayout = true
        defer { isChangingLayout = false }
        let previous = layout
        if newLayout == .preview, previous == .split {
            sourcePositionBeforePreview = textController.topVisibleLine
        } else if newLayout == .source {
            sourcePositionBeforePreview = nil
        }
        let window = view.window
        let hadFocus =
            window.map { ($0.firstResponder as? NSView)?.isDescendant(of: view) == true } ?? false
        layout = newLayout
        if newLayout != .source { lastPreviewLayout = newLayout }
        let preview: MarkdownPreviewView?
        if newLayout == .source {
            previewView?.hidePreview()
            preview = nil
        } else {
            let wasNewOrHidden = previewView == nil || previous == .source
            onWillShowPreview?()
            let ensured = ensurePreviewView()
            ensured.update(source: textController.shownText, immediate: wasNewOrHidden)
            preview = ensured
        }
        applyLayoutVisibility()
        if newLayout == .split, let preview {
            if sourcePositionBeforePreview != nil {
                // Hiding and showing a pane can temporarily resize the split view before
                // its host lays it out again. Restore both panes at their new widths.
                splitView.needsLayout = true
            } else {
                splitView.layoutSubtreeIfNeeded()
                preview.scrollToSourceLine(textController.topVisibleLine)
            }
        }
        if hadFocus { window?.makeFirstResponder(preferredFocusView) }
        onLayoutChange?(newLayout)
    }

    /// Toggles between `Source` and the last preview layout (`Split` initially).
    public func togglePreview() {
        setLayout(layout == .source ? lastPreviewLayout : .source)
    }

    /// Notifies the preview that the source text was shown or changed.
    public func sourceDidChange() {
        readySpare()
        guard layout != .source else { return }
        previewView?.update(source: textController.shownText)
    }

    private func readySpare() {
        guard spareTask == nil, let webViewSpare, !webViewSpare.isReady else { return }
        spareTask = Task { [weak self] in
            // Nothing cancels this task, so the sleep can't fail.
            try? await Task.sleep(for: Self.spareDelay)
            self?.webViewSpare?.prepare()
            self?.spareTask = nil
        }
    }

    public func reloadAfterGrantChange() {
        previewView?.reloadAfterGrantChange()
    }

    public func finishPreviewUpdates() async {
        await previewView?.finishUpdates()
    }

    /// Tears down WebKit when leaving Markdown preview (Hex, >3 MiB, or close).
    public func tearDownPreview() {
        let window = isViewLoaded ? view.window : nil
        let hadFocus =
            window.map { ($0.firstResponder as? NSView)?.isDescendant(of: view) == true } ?? false
        let wasPreviewing = layout != .source
        sourcePositionBeforePreview = nil
        previewView?.tearDown()
        previewView?.removeFromSuperview()
        previewView = nil
        if wasPreviewing {
            layout = .source
            if isViewLoaded { applyLayoutVisibility() }
            if hadFocus { window?.makeFirstResponder(preferredFocusView) }
            onLayoutChange?(.source)
        }
    }

    /// Detaches `textController` cleanly if the host takes it back (e.g. non-Markdown reuse).
    public func detachTextController() {
        tearDownPreview()
        textController.onViewportScroll = nil
        if textController.parent === self {
            textController.view.removeFromSuperview()
            textController.removeFromParent()
        }
    }

    private func ensurePreviewView() -> MarkdownPreviewView {
        if let previewView { return previewView }
        let preview = MarkdownPreviewView(
            parentFolder: parentFolder, spare: webViewSpare, grantAccess: grantAccess)
        preview.onOpenExternalURL = onOpenExternalURL
        preview.onOpenRelativeLink = onOpenRelativeLink
        preview.onRequestFolderGrant = onRequestFolderGrant
        preview.hasParentFolderGrant = hasParentFolderGrant
        preview.theme = theme
        preview.zoom = previewZoom
        preview.onPreviewScrollToLine = { [weak self] line in
            guard let self, self.layout == .split, self.sourcePositionBeforePreview == nil else {
                return
            }
            self.isSyncingFromPreview = true
            defer { self.isSyncingFromPreview = false }
            self.textController.scrollToLine(line)
        }
        splitView.addArrangedSubview(preview)
        previewView = preview
        return preview
    }

    private func wireSourceScrollSync() {
        textController.onViewportScroll = { [weak self] line in
            guard let self, !self.isSyncingFromPreview, self.layout == .split,
                self.sourcePositionBeforePreview == nil
            else { return }
            self.previewView?.scrollToSourceLine(line)
        }
    }

    private func applyLayoutVisibility() {
        switch layout {
        case .source:
            textController.view.isHidden = false
            previewView?.isHidden = true
            splitView.adjustSubviews()
        case .split:
            textController.view.isHidden = false
            previewView?.isHidden = false
            needsSplitPosition = true
            splitView.adjustSubviews()
            applySplitPositionIfNeeded()
        case .preview:
            textController.view.isHidden = true
            previewView?.isHidden = false
            splitView.adjustSubviews()
        }
    }

    private func applySplitPositionIfNeeded() {
        guard needsSplitPosition, layout == .split, isViewLoaded, splitView.bounds.width > 10 else {
            return
        }
        let available = splitView.bounds.width - splitView.dividerThickness
        guard available > 0 else { return }
        needsSplitPosition = false
        let target = round(available * splitFraction)
        guard abs(textController.view.frame.width - target) > 1 else { return }
        isAdjustingSplit = true
        defer { isAdjustingSplit = false }
        splitView.setPosition(target, ofDividerAt: 0)
    }

    override public func viewDidLayout() {
        super.viewDidLayout()
        applySplitPositionIfNeeded()
        guard !isChangingLayout, layout == .split, let position = sourcePositionBeforePreview else {
            return
        }
        sourcePositionBeforePreview = nil
        isSyncingFromPreview = true
        defer { isSyncingFromPreview = false }
        if textController.staysAtEnd {
            textController.scrollToEnd()
            previewView?.scrollToSourceLine(textController.topVisibleLine)
            return
        }
        textController.restoreVisibleLine(position)
        // Both panes target the saved line. Feeding AppKit's rounded scroll origin
        // back to WebKit can move the preview a pixel.
        previewView?.scrollToSourceLine(position)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        // Unhiding the source can report a transient divider position before Split
        // has restored the saved width.
        guard sourcePositionBeforePreview == nil else { return }
        guard !isAdjustingSplit, !needsSplitPosition, layout == .split,
            splitView.bounds.width > 10
        else { return }
        let available = splitView.bounds.width - splitView.dividerThickness
        guard available > 0 else { return }
        let leadingWidth = textController.view.frame.width
        let newFraction = Self.clampedSplitFraction(Double(leadingWidth / available))
        if abs(newFraction - splitFraction) > 0.005 {
            isRecordingSplitFraction = true
            splitFraction = newFraction
            isRecordingSplitFraction = false
            onSplitFractionChange?(newFraction)
        }
    }

    public func splitView(
        _ splitView: NSSplitView, canCollapseSubview subview: NSView
    ) -> Bool {
        false
    }
}
