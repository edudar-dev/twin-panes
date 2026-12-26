import AppKit
import TwinPanesCore
import WorkspaceKit

/// Read-only virtualized text surface (D77, docs/spec/editors.md#read-only-large-text-viewer).
/// It is window-sized, with scrollers for the whole text. Rows can wrap to the viewport,
/// and rows still loading or shaping draw blank.
///
/// It registers no dragged types, so a file dropped on it goes to the window, which opens
/// it (D-j). The editable text view has to hand such drags on itself.
@MainActor
final class VirtualTextView: NSView {
    /// Another content starts again from the top, in a viewport of its own.
    var content: (any VirtualTextContent)? {
        get { installedContent }
        set {
            latestCopy += 1
            installedContent = newValue
            showContent()
        }
    }
    private var installedContent: (any VirtualTextContent)?
    var onReadFailure: (@MainActor (any Error) -> Void)?
    var onTextWidthChange: (@MainActor (CGFloat) -> Void)?
    var onResize: (@MainActor () -> Void)?
    /// While set, a resize keeps the end of the text in view.
    var keepsTextEnd = false { didSet { placeWaitingDots() } }
    /// While set, room is kept under the text for the dots of a followed file.
    var showsFollowTail = false {
        didSet {
            guard showsFollowTail != oldValue else { return }
            fitToBounds()
            if keepsTextEnd { scrollToTextEnd() }
            placeWaitingDots()
        }
    }
    let waitingDots = WaitingDotsView()
    let newRows = NewRowPresenter()
    var showsGutter = true { didSet { fitToBounds() } }
    var wraps = false {
        didSet {
            if wraps { horizontalOffset = 0 }
            fitToBounds()
        }
    }
    private(set) var viewport: VirtualTextViewport?
    var wrapsLines = false {
        didSet {
            guard wrapsLines != oldValue else { return }
            let anchor = leadingByte
            pendingRevealByte = wrapsLines ? nil : anchor
            fitToBounds(anchoredAt: anchor)
        }
    }
    var isWrapping: Bool { wraps || wrapsLines }
    private(set) var horizontalOffset = 0.0
    /// Fits the largest line number known of; the text starts after it.
    private(set) var gutterWidth = 0.0
    /// Of the rows loaded so far. It only grows for one content, so that scrolling away
    /// from a long row doesn't pull the view sideways.
    private var widestRow = 0.0

    /// What is selected, in file bytes (D77, docs/spec/editors.md#read-only-large-text-viewer): the anchor is where it
    /// began and the head where a motion or drag moves it. Another content resets it.
    var selection = VirtualTextSelection.caret(at: 0) {
        didSet { selectionDidChange(from: oldValue) }
    }
    var onSelectionChange: (@MainActor (VirtualTextSelection) -> Void)?
    /// Called when the user takes the view somewhere, by clicking, scrolling or a key, or
    /// presses Escape: what was still to move it no longer should.
    var onUserNavigation: (@MainActor () -> Void)?
    /// Called when Copy is refused or fails, to say so in the status line.
    var onCopyRefusal: (@MainActor (VirtualTextCopyRefusal) -> Void)?
    var copyLimit = VirtualTextView.maxCopyBytes
    /// Where Copy writes: the window's pasteboard unless a test sets its own.
    var pasteboard: NSPasteboard {
        get { ownPasteboard ?? windowPasteboard }
        set { ownPasteboard = newValue }
    }
    private var ownPasteboard: NSPasteboard?
    /// The only Copy whose answer is still wanted: a later one, or another content, moves it
    /// on.
    var latestCopy = 0
    /// The column Up and Down keep to, until the selection is set by anything else.
    var desiredCaretX: CGFloat?
    /// The head is at the end of a row without a line break, not at the start of the next,
    /// which is the same byte. Any change of the selection resets it.
    var isCaretAtRowEnd = false {
        didSet { needsDisplay = true }
    }
    /// Where `reveal(_:)` has still to scroll sideways, once its row loads. Scrolling or
    /// selecting anything else drops it.
    var pendingRevealByte: UInt64?
    var dragState: VirtualTextDragState?
    var autoscrollTimer: Timer?

    static var defaultFont: NSFont {
        .monospacedSystemFont(ofSize: TextModeViewController.fontSize, weight: .regular)
    }
    var font: NSFont = VirtualTextView.defaultFont {
        didSet {
            guard font != oldValue else { return }
            updateFontMetrics()
            if let current = installedContent {
                replaceContentPreservingPosition(current)
            } else {
                fitToBounds()
            }
        }
    }
    var colors = EditorColors.system {
        didSet {
            guard colors != oldValue else { return }
            needsDisplay = true
            waitingDots.color = colors.gutterText
        }
    }
    private(set) var rowHeight: Double = 16
    /// From a row's top.
    private(set) var baselineOffset: Double = 12
    let inset = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 4)
    private static let wheelStepRows = 3.0

    let scrollers: VirtualScrollers
    var scroller: NSScroller { scrollers.vertical }
    var horizontalScroller: NSScroller { scrollers.horizontal }
    private let shapingQueue: DispatchQueue?

    init(
        frame: NSRect = .zero, shapingQueue: DispatchQueue? = nil,
        scrollers: VirtualScrollers = VirtualScrollers()
    ) {
        self.shapingQueue = shapingQueue
        self.scrollers = scrollers
        super.init(frame: frame)
        newRows.surface = self
        updateFontMetrics()
        // Views don't clip by default; partly scrolled rows would paint outside.
        clipsToBounds = true
        scrollers.attach(
            to: self,
            verticalAction: #selector(scrollerMoved(_:)),
            horizontalAction: #selector(horizontalScrollerMoved(_:)))
        scrollers.onStyleChange = { [weak self] in self?.scrollerStyleDidChange() }
        setAccessibilityRole(.textArea)
        fitToBounds()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    /// Always fills `bounds` with an opaque background color; declaring opacity lets
    /// AppKit back the view with an opaque layer so CoreText font smoothing matches
    /// `NSTextView`.
    override var isOpaque: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { scrollers.clearHoverAndTimers() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        scrollers.clearHoverAndTimers()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        scrollers.updateTrackingAreas(in: self)
    }

    override func mouseEntered(with event: NSEvent) {
        if !scrollers.handleMouseEntered(with: event) { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if !scrollers.handleMouseExited(with: event) { super.mouseExited(with: event) }
    }

    private func scrollerStyleDidChange() {
        fitToBounds(anchoredAt: leadingByte)
        if wraps { onTextWidthChange?(max(1, viewportWidth - inset.left - inset.right)) }
    }

    private func updateFontMetrics() {
        rowHeight = TextLineMetrics.lineHeight(for: font)
        baselineOffset = TextLineMetrics.baselineOffset(for: font)
    }

    private func showContent() {
        horizontalOffset = 0
        widestRow = 0
        dragState = nil
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        scrollers.hideAllImmediately()
        selection = .caret(at: content?.extent.textBytes.lowerBound ?? 0)
        viewport = content.map {
            VirtualTextViewport(
                content: $0, font: font, rowHeight: rowHeight, shapingQueue: shapingQueue)
        }
        viewport?.onChange = { [weak self] in self?.viewportDidChange() }
        viewport?.onReadFailure = { [weak self] in self?.onReadFailure?($0) }
        fitToBounds()
    }

    func replaceContentPreservingPosition(_ next: any VirtualTextContent, wrapping: Bool? = nil) {
        let selected = selection
        let top = leadingByte
        if let wrapping { wraps = wrapping }
        installedContent = next
        showContent()
        selection = selected.clamped(to: next.extent.textBytes)
        pendingRevealByte = isWrapping ? nil : top
        if let top { viewport?.move { $0.jump(toByte: top) } }
    }

    var isAtTextEnd: Bool { viewport?.scroll.isAtTextEnd ?? true }

    /// Shows the end of the text without moving the selection.
    func scrollToTextEnd() {
        pendingRevealByte = nil
        viewport?.move { $0.scrollToTextEnd() }
    }

    private var leadingByte: UInt64? {
        guard horizontalOffset > 0, let viewport,
            let row = viewport.visibleRows.first.flatMap({ $0 }),
            let line = viewport.lines.line(for: row.id)
        else { return viewport?.topByte }
        let unit = line.characterUnit(
            atX: horizontalOffset, in: row.text, limit: row.contentUnitCount)
        return row.byteOffsets.indices.contains(unit) ? row.byteOffsets[unit] : viewport.topByte
    }

    // MARK: Geometry

    private var scrollerThickness: CGFloat { scrollers.scrollerThickness }

    private var reservedScrollerWidth: CGFloat { scrollers.reservedWidth }

    var viewportWidth: Double {
        max(0, Double(bounds.width - reservedScrollerWidth) - gutterWidth)
    }

    private var contentWidth: Double { isWrapping ? 0 : widestRow + inset.left + inset.right }

    private var maxHorizontalOffset: Double { max(0, contentWidth - viewportWidth) }

    private var hasHorizontalOverflow: Bool { maxHorizontalOffset > 0 }

    private var horizontalScrollerHeight: CGFloat {
        scrollers.reservedHeight(hasHorizontalOverflow: hasHorizontalOverflow)
    }

    /// What the text shows through, between the gutter and the scrollers.
    var textRect: NSRect {
        NSRect(
            x: gutterWidth, y: 0, width: viewportWidth,
            height: max(0, bounds.height - horizontalScrollerHeight))
    }

    /// A row's top; `index` counts from the top row in view.
    func rowTop(_ index: Int) -> Double {
        inset.top + Double(index) * rowHeight - (viewport?.scroll.topRowInset ?? 0)
    }

    private var textHeight: Double {
        let tail = showsFollowTail ? WaitingDotsView.stripHeight : 0
        return max(0, Double(textRect.height - tail) - inset.top - inset.bottom)
    }

    /// The dots wait under the last row, for as long as the view follows the end of it.
    private func placeWaitingDots() {
        guard showsFollowTail, keepsTextEnd, content != nil, isAtTextEnd, let viewport else {
            return waitingDots.hide()
        }
        waitingDots.color = colors.gutterText
        waitingDots.show(
            under: CGFloat(rowTop(viewport.visibleRows.count)),
            from: textRect.minX + inset.left, in: self)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        let step = StepTiming.start("resize virtual text")
        defer { step?.end() }
        super.resizeSubviews(withOldSize: oldSize)
        fitToBounds()
        if keepsTextEnd { scrollToTextEnd() }
        placeWaitingDots()
        newRows.refresh()
        onTextWidthChange?(max(1, viewportWidth - inset.left - inset.right))
        onResize?()
    }

    /// Sizes the gutter, places the scrollers and tells the viewport how much height is
    /// left for rows.
    private func fitToBounds(anchoredAt byte: UInt64? = nil) {
        let lineCount = viewport.map { Int(clamping: $0.scroll.extent.lineCount) }
        gutterWidth =
            showsGutter
            ? lineCount.map { Double(LineNumbering.thickness(forLineCount: $0)) } ?? 0 : 0
        horizontalOffset = min(horizontalOffset, maxHorizontalOffset)
        let thickness = scrollerThickness
        let showHorizontal = hasHorizontalOverflow
        let verticalScrollable = (viewport?.scroll.knobProportion ?? 1) < 1
        let verticalCorner = scrollers.style == .overlay && showHorizontal ? thickness : 0
        scroller.frame = NSRect(
            x: bounds.width - thickness, y: 0, width: thickness,
            height: scrollers.style == .legacy
                ? textRect.height : max(0, bounds.height - verticalCorner))
        horizontalScroller.isHidden = !showHorizontal
        let horizontalCorner = scrollers.style == .overlay && verticalScrollable ? thickness : 0
        horizontalScroller.frame = NSRect(
            x: textRect.minX, y: bounds.height - thickness,
            width: max(0, viewportWidth - horizontalCorner), height: thickness)
        let height = textHeight
        let width: CGFloat? = wrapsLines ? max(1, viewportWidth - inset.left - inset.right) : nil
        if width != viewport?.wrapWidth {
            desiredCaretX = nil
            isCaretAtRowEnd = false
            viewport?.setWrapWidth(width, anchoredAt: byte)
        }
        if let viewport, viewport.scroll.viewHeight != height {
            // Comes back here through `onChange`, with the heights then equal.
            viewport.move { $0.setViewHeight(height) }
        } else {
            updateScrollers()
            needsDisplay = true
        }
    }

    private func viewportDidChange() {
        guard let viewport else { return }
        let step = StepTiming.start("virtual text viewport changed")
        defer { step?.end() }
        for row in viewport.loadedRows {
            guard let line = viewport.lines.line(for: row.id) else { continue }
            widenToFit(line)
        }
        fitToBounds()
        revealPendingColumn()
        placeWaitingDots()
        newRows.refresh()
    }

    /// Counts a shaped row's width towards the scrollable width. The shaping queue can
    /// finish a row after `viewportDidChange` has summed the widths, so a reveal counts
    /// the row it reads as well.
    func widenToFit(_ line: ShapedTextLine) {
        // Whole points, so that the scroller reaches its end exactly.
        widestRow = max(widestRow, Double(line.width).rounded(.up))
    }

    // MARK: Scrolling

    private func updateScrollers() {
        let knobProportion = viewport?.scroll.knobProportion ?? 1
        scroller.knobProportion = knobProportion
        scroller.doubleValue = viewport?.scroll.knobValue ?? 0
        scroller.isEnabled = knobProportion < 1
        let limit = maxHorizontalOffset
        horizontalScroller.knobProportion = limit > 0 ? viewportWidth / contentWidth : 1
        horizontalScroller.doubleValue = limit > 0 ? horizontalOffset / limit : 0
        horizontalScroller.isEnabled = limit > 0
        scrollers.syncAvailability()
        scrollers.updateTrackingAreas(in: self)
    }

    func scrollHorizontally(to offset: Double) {
        guard !isWrapping else { return }
        pendingRevealByte = nil
        horizontalOffset = min(max(0, offset), maxHorizontalOffset)
        updateScrollers()
        needsDisplay = true
    }

    @objc private func scrollerMoved(_ sender: NSScroller) {
        let part = sender.hitPart
        let value = sender.doubleValue
        scrollers.reveal(.vertical)
        onUserNavigation?()
        pendingRevealByte = nil
        viewport?.move { scroll in
            switch part {
            case .decrementPage: scroll.scroll(by: -scroll.viewHeight)
            case .incrementPage: scroll.scroll(by: scroll.viewHeight)
            default: scroll.setKnobValue(value)
            }
        }
    }

    @objc private func horizontalScrollerMoved(_ sender: NSScroller) {
        scrollers.reveal(.horizontal)
        onUserNavigation?()
        switch sender.hitPart {
        case .decrementPage: scrollHorizontally(to: horizontalOffset - viewportWidth)
        case .incrementPage: scrollHorizontally(to: horizontalOffset + viewportWidth)
        default: scrollHorizontally(to: (sender.doubleValue * maxHorizontalOffset).rounded())
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? 1 : rowHeight * Self.wheelStepRows
        let dx = Double(event.scrollingDeltaX) * step
        let dy = Double(event.scrollingDeltaY) * step
        guard dx != 0 || dy != 0 else { return super.scrollWheel(with: event) }
        onUserNavigation?()
        if dx != 0 {
            scrollHorizontally(to: horizontalOffset - dx)
            scrollers.reveal(.horizontal)
        }
        pendingRevealByte = nil
        if dy != 0 {
            viewport?.move { $0.scroll(by: -dy) }
            scrollers.reveal(.vertical)
        }
    }
}
