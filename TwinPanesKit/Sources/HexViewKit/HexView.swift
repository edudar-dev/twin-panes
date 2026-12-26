import AppKit
import WorkspaceKit

/// Where a hex view gets its bytes. `cachedBytes` must never block (it's called while
/// drawing) and returns all of `range` or nil; `prefetch` loads in the background and
/// calls back on the main actor with the error, if any.
@MainActor
public protocol HexViewDataSource: AnyObject {
    var length: UInt64 { get }
    /// Editable sources advance this after every content, identity or lifetime change.
    var contentRevision: UInt64 { get }
    func cachedBytes(_ range: Range<UInt64>) -> Data?
    func prefetch(_ range: Range<UInt64>, completion: @escaping @MainActor (Error?) -> Void)
    /// Blocking read, used for small synchronous reads.
    func read(_ range: Range<UInt64>) throws -> Data
    /// Uncached read for copying a selection without evicting the view's page cache.
    func readForCopy(
        _ range: Range<UInt64>, completion: @escaping @MainActor (Result<Data, Error>) -> Void)
    /// The parts of `range` holding edited bytes, sorted, for the changed-bytes fill.
    func modifiedRanges(in range: Range<UInt64>) -> [Range<UInt64>]
}

extension HexViewDataSource {
    public var contentRevision: UInt64 { 0 }
    public func readForCopy(
        _ range: Range<UInt64>, completion: @escaping @MainActor (Result<Data, Error>) -> Void
    ) {
        completion(Result { try read(range) })
    }

    public func modifiedRanges(in range: Range<UInt64>) -> [Range<UInt64>] { [] }
}

/// One edit requested by the view; an empty range inserts before the cursor.
public struct HexEditRequest: Sendable {
    public let range: Range<UInt64>
    public enum Replacement: Equatable, Sendable {
        case bytes(Data)
        /// Zeroes the request's range without allocating replacement bytes.
        case zeros
    }
    public enum Kind: Sendable {
        case typing, backwardDeletion, forwardDeletion, selectionDeletion, clipboard
    }
    public let replacement: Replacement
    public let kind: Kind
    public let column: HexLayout.Column
    public let cursorAfter: UInt64

    public init(
        range: Range<UInt64>, replacement: Replacement, column: HexLayout.Column,
        cursorAfter: UInt64, kind: Kind = .typing
    ) {
        self.range = range
        self.replacement = replacement
        self.kind = kind
        self.column = column
        self.cursorAfter = cursorAfter
    }
}

@MainActor
public protocol HexViewDelegate: AnyObject {
    func hexViewSelectionDidChange(_ view: HexView)
    /// A copy was refused because the selection exceeds `HexCopy.maxBytes`.
    func hexView(_ view: HexView, selectionTooLargeToCopy range: Range<UInt64>)
    /// Loading the bytes to show failed. Called once per failed range; the view shows
    /// placeholders and doesn't retry that range until it scrolls or reloads.
    func hexView(_ view: HexView, didFailToRead error: Error)
    /// A background prefetch landed and the view is about to redraw with the new bytes.
    func hexViewDidLoadBytes(_ view: HexView)
    /// Called before an edit reads uncached bytes from `dataSource`, so the delegate can
    /// refuse (for example, starting an iCloud download before a synchronous read would
    /// block). Return false to refuse (the view beeps).
    func hexViewWillBeginEdit(_ view: HexView) -> Bool
    /// Whether edit menu commands are enabled. Defaults to read-only.
    func hexViewCanEdit(_ view: HexView) -> Bool
    func hexView(_ view: HexView, didRefuseClipboard message: String)
    /// Applies the replacement before returning true; the data source must expose its
    /// new length and bytes immediately. False refuses the edit. Defaults to read-only.
    func hexView(_ view: HexView, apply request: HexEditRequest) -> Bool
    /// Handles a large paste payload (UTF-8 bytes from the pasteboard) by streaming it off
    /// the main actor into the add buffer. Return true if the delegate took ownership.
    func hexView(_ view: HexView, streamPaste utf8Data: Data, format: HexCopy.Format) -> Bool
    /// A character typed in the text column that its encoding can't represent.
    func hexView(_ view: HexView, cannotEncode character: Character)
    /// The active column switched between hex and text (e.g. via Tab).
    func hexViewDidChangeColumn(_ view: HexView)
    /// The scroll position changed.
    func hexViewDidScroll(_ view: HexView)
}

extension HexViewDelegate {
    public func hexView(_ view: HexView, didFailToRead error: Error) {}
    public func hexViewDidLoadBytes(_ view: HexView) {}
    public func hexViewWillBeginEdit(_ view: HexView) -> Bool { true }
    public func hexViewCanEdit(_ view: HexView) -> Bool { false }
    public func hexView(_ view: HexView, didRefuseClipboard message: String) {}
    public func hexView(_ view: HexView, apply request: HexEditRequest) -> Bool { false }
    public func hexView(
        _ view: HexView, streamPaste utf8Data: Data, format: HexCopy.Format
    ) -> Bool { false }
    public func hexView(_ view: HexView, cannotEncode character: Character) {}
    public func hexViewDidChangeColumn(_ view: HexView) {}
    public func hexViewDidScroll(_ view: HexView) {}
}

/// Virtualized hex/text view (docs/spec/editors.md#hex-mode). The view is window-sized and draws only
/// the visible rows; a `HexScrollPosition` maps the scroller and wheel to a pixel
/// offset into the full content, so 4 GB files scroll without a giant document view.
/// Rows whose bytes aren't cached yet draw as placeholders and redraw when they land.
@MainActor
public final class HexView: NSView {
    public weak var dataSource: HexViewDataSource? {
        didSet { reloadData() }
    }
    public weak var delegate: HexViewDelegate?

    public var options = HexViewOptions() {
        didSet {
            if options != oldValue {
                clipboardDestinationRevision &+= 1
                relayout(keepingRow: true)
            }
        }
    }

    private static let defaultFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    public var font = HexView.defaultFont {
        didSet {
            guard font != oldValue else { return }
            rebuildGlyphTable()
            relayout(keepingRow: true)
        }
    }

    public var colors = EditorColors.system {
        didSet {
            guard colors != oldValue else { return }
            needsDisplay = true
        }
    }

    public internal(set) var layout = HexLayout(options: HexViewOptions(), length: 0)
    public internal(set) var selection = HexSelection(length: 0) {
        didSet { clipboardDestinationRevision &+= 1 }
    }
    /// Ranges drawn with the find highlight (all matches), sorted and non-overlapping.
    public var highlights: [Range<UInt64>] = [] {
        didSet { needsDisplay = true }
    }
    /// Typing inserts before the cursor, which may also sit after the last byte and is
    /// drawn as a bar (D63, docs/spec/editors.md#hex-mode); off, typing overwrites and the cursor is a
    /// box on a byte.
    public var isInsertMode = false {
        didSet {
            guard isInsertMode != oldValue else { return }
            selection.includesEndPosition = isInsertMode
            pendingNibble = nil
            relayout(keepingRow: true)
            delegate?.hexViewSelectionDidChange(self)
        }
    }
    /// The column the cursor and copy work in; Tab switches it.
    public internal(set) var activeColumn: HexLayout.Column = .hex {
        didSet { clipboardDestinationRevision &+= 1 }
    }

    var clipboardDestinationRevision: UInt64 = 0
    var parsePaste: @Sendable (String, HexCopy.Format) async throws -> Data = ClipboardWork.parse
    /// Where Copy, Cut and Paste read and write: the window's pasteboard unless a test sets
    /// its own, so that tests never replace the user's clipboard.
    var pasteboard: NSPasteboard {
        get { ownPasteboard ?? windowPasteboard }
        set { ownPasteboard = newValue }
    }
    private var ownPasteboard: NSPasteboard?

    var position = HexScrollPosition(rowCount: 1, rowHeight: 16, viewHeight: 0)
    var horizontalOffset: Double = 0
    var glyphTable = HexGlyphTable(font: HexView.defaultFont)
    private(set) var glyphTableBuilds = 1
    var charWidth: Double = 8
    var rowHeight: Double = 16
    let inset = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 4)
    let scrollers: VirtualScrollers
    var scroller: NSScroller { scrollers.vertical }
    var horizontalScroller: NSScroller { scrollers.horizontal }
    var pendingPrefetch: Range<UInt64>?
    /// The last prefetch range that failed; not asked for again until the view needs a
    /// different range or reloads, so a persistent read error can't loop.
    var failedPrefetch: Range<UInt64>?
    /// The byte whose high nibble was just typed in the hex column; the next hex digit
    /// sets its low nibble. Any cursor move clears it.
    var pendingNibble: UInt64?

    public convenience override init(frame: NSRect) {
        self.init(frame: frame, scrollers: VirtualScrollers())
    }

    init(frame: NSRect, scrollers: VirtualScrollers) {
        self.scrollers = scrollers
        super.init(frame: frame)
        // Since macOS 14 views don't clip by default; without this the background
        // fill and partly scrolled rows paint over the tab bar above the view.
        clipsToBounds = true
        scrollers.attach(
            to: self,
            verticalAction: #selector(scrollerMoved(_:)),
            horizontalAction: #selector(horizontalScrollerMoved(_:)))
        scrollers.onStyleChange = { [weak self] in self?.relayout(keepingRow: true) }
        setAccessibilityRole(.textArea)
        updateFontMetrics()
        relayout(keepingRow: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { scrollers.clearHoverAndTimers() }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        scrollers.clearHoverAndTimers()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        scrollers.updateTrackingAreas(in: self)
    }

    public override func mouseEntered(with event: NSEvent) {
        if !scrollers.handleMouseEntered(with: event) { super.mouseEntered(with: event) }
    }

    public override func mouseExited(with event: NSEvent) {
        if !scrollers.handleMouseExited(with: event) { super.mouseExited(with: event) }
    }

    public var length: UInt64 { dataSource?.length ?? 0 }

    /// Call after the data source's content changed.
    public func reloadData() {
        selection = HexSelection(length: length, includesEndPosition: isInsertMode)
        horizontalOffset = 0
        scrollers.hideAllImmediately()
        finishReload(keepingRow: false)
    }

    /// Call after the data source's length changed while keeping the scroll position.
    public func contentLengthDidChange() {
        let previous = selection
        var clamped = HexSelection(length: length, includesEndPosition: isInsertMode)
        if length > 0 || isInsertMode {
            clamped.move(to: previous.anchor)
            clamped.move(to: previous.cursor, extending: previous.anchor != previous.cursor)
        }
        selection = clamped
        finishReload(keepingRow: true)
    }

    private func finishReload(keepingRow: Bool) {
        pendingPrefetch = nil
        failedPrefetch = nil
        pendingNibble = nil
        relayout(keepingRow: keepingRow)
        delegate?.hexViewSelectionDidChange(self)
    }

    // MARK: Geometry

    var scrollerThickness: CGFloat { scrollers.scrollerThickness }

    var reservedScrollerWidth: CGFloat { scrollers.reservedWidth }

    var viewportWidth: Double { max(0, Double(bounds.width - reservedScrollerWidth)) }

    var contentWidth: Double {
        Double(layout.totalCells) * charWidth + inset.left + inset.right
    }

    var maxHorizontalOffset: Double { max(0, contentWidth - viewportWidth) }

    var hasHorizontalOverflow: Bool { maxHorizontalOffset > 0 }

    var horizontalScrollerHeight: CGFloat {
        scrollers.reservedHeight(hasHorizontalOverflow: hasHorizontalOverflow)
    }

    var contentHeight: Double {
        max(0, Double(bounds.height - horizontalScrollerHeight) - inset.top - inset.bottom)
    }

    private func rebuildGlyphTable() {
        glyphTable = HexGlyphTable(font: font)
        glyphTableBuilds += 1
        updateFontMetrics()
    }

    private func updateFontMetrics() {
        let ascent = Double(font.ascender), descent = Double(-font.descender)
        charWidth = glyphTable.advance
        rowHeight = (ascent + descent + Double(font.leading)).rounded(.up) + 3
    }

    func relayout(keepingRow: Bool) {
        let textWidth = viewportWidth - inset.left - inset.right
        let topOffset = keepingRow ? layout.rowStart(position.topRow) : 0
        layout = HexLayout(
            options: options, length: length,
            availableCells: max(0, Int(textWidth / max(charWidth, 1))),
            includesEndPosition: isInsertMode)
        position = HexScrollPosition(
            rowCount: layout.rowCount, rowHeight: rowHeight, viewHeight: contentHeight)
        if keepingRow { position.scrollToTop(row: layout.row(of: topOffset)) }
        horizontalOffset = min(horizontalOffset, maxHorizontalOffset)
        layoutScrollers()
        updateScroller()
        needsDisplay = true
    }

    func layoutScrollers() {
        let thickness = scrollerThickness
        let hHeight = horizontalScrollerHeight
        let showHorizontal = hasHorizontalOverflow
        let vCorner = scrollers.style == .overlay && showHorizontal ? thickness : 0
        scroller.frame = NSRect(
            x: bounds.width - thickness, y: 0, width: thickness,
            height: scrollers.style == .legacy
                ? max(0, bounds.height - hHeight) : max(0, bounds.height - vCorner))
        horizontalScroller.isHidden = !showHorizontal
        let hCorner = scrollers.style == .overlay && position.maxOffset > 0 ? thickness : 0
        let hWidth =
            scrollers.style == .legacy
            ? max(0, bounds.width - thickness) : max(0, bounds.width - hCorner)
        horizontalScroller.frame = NSRect(
            x: 0, y: bounds.height - thickness, width: hWidth, height: thickness)
    }

    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        if case .autoFit = options.bytesPerRow, oldSize.width != bounds.width {
            relayout(keepingRow: true)
        } else {
            horizontalOffset = min(horizontalOffset, maxHorizontalOffset)
            position.setViewHeight(contentHeight)
            layoutScrollers()
            updateScroller()
        }
    }

    // MARK: Scrolling

    func updateScroller() {
        scroller.knobProportion = CGFloat(position.knobProportion)
        scroller.doubleValue = position.knobValue
        scroller.isEnabled = position.maxOffset > 0
        let maxH = maxHorizontalOffset
        horizontalScroller.knobProportion =
            contentWidth > 0 ? CGFloat(min(1, viewportWidth / contentWidth)) : 1
        horizontalScroller.doubleValue = maxH > 0 ? horizontalOffset / maxH : 0
        horizontalScroller.isEnabled = maxH > 0
        scrollers.syncAvailability()
        scrollers.updateTrackingAreas(in: self)
    }

    func setHorizontalOffset(_ value: Double) {
        horizontalOffset = min(max(0, value), maxHorizontalOffset)
    }

    @objc func scrollerMoved(_ sender: NSScroller) {
        scrollers.reveal(.vertical)
        switch sender.hitPart {
        case .decrementPage: position.scroll(by: -contentHeight)
        case .incrementPage: position.scroll(by: contentHeight)
        default: position.setKnobValue(sender.doubleValue)
        }
        didScroll()
    }

    @objc func horizontalScrollerMoved(_ sender: NSScroller) {
        scrollers.reveal(.horizontal)
        switch sender.hitPart {
        case .decrementPage: setHorizontalOffset(horizontalOffset - viewportWidth)
        case .incrementPage: setHorizontalOffset(horizontalOffset + viewportWidth)
        default:
            setHorizontalOffset(
                (min(max(0, sender.doubleValue), 1) * maxHorizontalOffset).rounded())
        }
        didScroll()
    }

    public override func scrollWheel(with event: NSEvent) {
        let dy =
            event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaY) : Double(event.scrollingDeltaY) * rowHeight * 3
        let dx =
            event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaX) : Double(event.scrollingDeltaX) * charWidth * 3
        guard dy != 0 || dx != 0 else { return super.scrollWheel(with: event) }
        if dy != 0 {
            position.scroll(by: -dy)
            scrollers.reveal(.vertical)
        }
        if dx != 0 {
            setHorizontalOffset(horizontalOffset - dx)
            scrollers.reveal(.horizontal)
        }
        didScroll()
    }

    func didScroll() {
        updateScroller()
        needsDisplay = true
        window?.invalidateRestorableState()
        delegate?.hexViewDidScroll(self)
    }

    /// The first row at least partly on screen.
    public var topRow: UInt64 { position.topRow }

    /// Scrolls so `row` is the top row, as far as the content allows.
    public func scroll(toTopRow row: UInt64) {
        position.scrollToTop(row: row)
        didScroll()
    }

    /// Moves the cursor to `offset` and scrolls it into view, a third from the top.
    public func go(to offset: UInt64) {
        selection.move(to: offset)
        let row = layout.row(of: selection.cursor)
        let lead = UInt64(max(0, position.viewHeight / rowHeight / 3))
        position.scrollToTop(row: row >= lead ? row - lead : 0)
        selectionChanged(reveal: true)
    }

    /// Selects `range` and scrolls its start into view, a third from the top if it was
    /// off screen, or minimally if its row was partly clipped.
    public func select(_ range: Range<UInt64>) {
        selection.select(range)
        let row = layout.row(of: range.lowerBound)
        if !position.visibleRows.contains(row) {
            let lead = UInt64(max(0, position.viewHeight / rowHeight / 3))
            position.scrollToTop(row: row >= lead ? row - lead : 0)
        } else {
            position.reveal(row: row)
        }
        selectionChanged(reveal: false)
    }

    /// Drops any half-typed hex byte marker without moving the selection.
    public func clearPendingNibble() {
        guard pendingNibble != nil else { return }
        pendingNibble = nil
        needsDisplay = true
    }

    func selectionChanged(reveal: Bool, pendingNibble nibble: UInt64? = nil) {
        pendingNibble = nibble
        if reveal {
            position.reveal(row: layout.row(of: selection.cursor))
            revealCursorHorizontally()
        }
        didScroll()
        delegate?.hexViewSelectionDidChange(self)
    }

    private func revealCursorHorizontally() {
        guard maxHorizontalOffset > 0, layout.length > 0 else { return }
        let rowStart = layout.rowStart(layout.row(of: selection.cursor))
        let colIndex = Int(selection.cursor - rowStart)
        let leftCell = activeColumn == .hex ? layout.hexCell(colIndex) : layout.textCell(colIndex)
        let widthCells = activeColumn == .hex ? 2 : 1
        let leftX = inset.left + Double(leftCell) * charWidth
        let rightX = inset.left + Double(leftCell + widthCells) * charWidth + 4
        if leftX < horizontalOffset {
            setHorizontalOffset(leftX - inset.left)
        } else if rightX > horizontalOffset + viewportWidth {
            setHorizontalOffset(rightX - viewportWidth)
        }
    }
}
