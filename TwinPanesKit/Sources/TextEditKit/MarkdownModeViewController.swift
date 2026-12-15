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

    private var parentFolder: URL
    private var grantAccess: @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?)
    private let splitView = NSSplitView()
    private var isAdjustingSplit = false
    private var isRecordingSplitFraction = false
    private var needsSplitPosition = false
    private var isSyncingFromPreview = false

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
        let previous = layout
        let window = view.window
        let hadFocus =
            window.map { ($0.firstResponder as? NSView)?.isDescendant(of: view) == true } ?? false
        layout = newLayout
        if newLayout != .source { lastPreviewLayout = newLayout }
        if newLayout == .source {
            previewView?.hidePreview()
        } else {
            let wasNewOrHidden = previewView == nil || previous == .source
            onWillShowPreview?()
            let preview = ensurePreviewView()
            preview.update(source: textController.shownText, immediate: wasNewOrHidden)
            if newLayout == .split {
                preview.scrollToSourceLine(textController.topVisibleLine)
            }
        }
        applyLayoutVisibility()
        if hadFocus { window?.makeFirstResponder(preferredFocusView) }
        onLayoutChange?(newLayout)
    }

    /// Toggles between `Source` and the last preview layout (`Split` initially).
    public func togglePreview() {
        setLayout(layout == .source ? lastPreviewLayout : .source)
    }

    /// Notifies the preview that the source text changed.
    public func sourceDidChange() {
        guard layout != .source else { return }
        previewView?.update(source: textController.shownText)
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
        let preview = MarkdownPreviewView(parentFolder: parentFolder, grantAccess: grantAccess)
        preview.onOpenExternalURL = onOpenExternalURL
        preview.onOpenRelativeLink = onOpenRelativeLink
        preview.onRequestFolderGrant = onRequestFolderGrant
        preview.hasParentFolderGrant = hasParentFolderGrant
        preview.onPreviewScrollToLine = { [weak self] line in
            guard let self, self.layout == .split else { return }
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
            guard let self, !self.isSyncingFromPreview, self.layout == .split else { return }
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
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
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
