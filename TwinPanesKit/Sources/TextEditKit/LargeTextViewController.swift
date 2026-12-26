import AppKit
import TwinPanesCore
import WorkspaceKit

/// Where the large-text viewer is in a text, in file bytes: what a switch to or from Hex and
/// a saved tab carry (D75, D77, docs/spec/editors.md#read-only-large-text-viewer).
public struct LargeTextPlace: Equatable, Sendable {
    public var selectedBytes: Range<UInt64>
    /// Where the top row starts.
    public var topByte: UInt64

    public init(selectedBytes: Range<UInt64>, topByte: UInt64) {
        self.selectedBytes = selectedBytes
        self.topByte = topByte
    }
}

/// The read-only viewer Text mode shows for a text too large to edit (D-b, D-g): a banner
/// saying why, over the virtualized surface of what a `LargeTextReader` reads. Releasing it
/// ends the reading.
@MainActor
public final class LargeTextViewController: NSViewController {
    public var readOnlyReason: LargeTextReadOnlyReason {
        get { banner.reason }
        set { banner.reason = newValue }
    }
    /// The configured editable-text file size limit reflected in the banner copy.
    public var editableTextByteLimit: UInt64 {
        get { banner.fileByteLimit }
        set { banner.fileByteLimit = newValue }
    }
    /// Applies updated font and color preferences live while keeping scroll position and selection.
    public func applyAppearance(font: NSFont, colors: EditorColors) {
        textView.font = font
        textView.colors = colors
    }
    /// Whether the file can be written, which names the banner's button.
    public var canSave: Bool {
        get { banner.canSave }
        set { banner.canSave = newValue }
    }
    /// The banner's button.
    public var onSwitchToHex: (@MainActor () -> Void)? {
        get { banner.onSwitchToHex }
        set { banner.onSwitchToHex = newValue }
    }
    /// What to show in the status line, which the host words.
    public private(set) var status = LargeTextStatus() {
        didSet {
            if status != oldValue { onStatusChange?() }
        }
    }
    public var onStatusChange: (@MainActor () -> Void)?
    /// Whether lines are reflowed to the viewer width.
    public var wrapsLines: Bool {
        get { textView.wrapsLines }
        set { textView.wrapsLines = newValue }
    }
    /// While set, a view at the end of the text stays there as it grows, and a text that is
    /// replaced is shown from its end. Scrolling away from the end pauses the first.
    public var followsEnd = false {
        didSet {
            if followsEnd != oldValue { staysAtEnd = followsEnd }
            textView.showsFollowTail = followsEnd
            if !followsEnd { textView.newRows.reset() }
            showScrollToEnd()
        }
    }
    /// Set by scrolling, not by a resize, which keeps the end in view while this is set.
    private var staysAtEnd = false {
        didSet {
            textView.keepsTextEnd = staysAtEnd
            showScrollToEnd()
        }
    }

    /// The user has moved the view and `staysAtEnd` has not caught up, which waits a turn
    /// for the view to move. A reading, and text appended, look first, so they can't pull it back.
    private var isNavigationUnseen = false

    private func showScrollToEnd() {
        guard isViewLoaded else { return }
        scrollToEndButton.isHidden = !followsEnd || staysAtEnd
    }

    private(set) lazy var scrollToEndButton = ScrollToEndButton.install(in: textView) {
        [weak self] in self?.scrollToEnd()
    }

    public var isAtTextEnd: Bool { textView.content != nil && textView.isAtTextEnd }

    /// Shows the end of the text, also of one still to be read.
    public func scrollToEnd() {
        staysAtEnd = followsEnd
        cancelLineJump()
        dropTopLookup()
        textView.scrollToTextEnd()
    }

    /// What takes the keyboard.
    public var textSurface: NSView { textView }
    /// The byte offset after any byte order mark in the current reading.
    public var textStart: UInt64? { content?.extent.textBytes.lowerBound }
    /// Sorted byte ranges highlighted by Find All.
    public private(set) var highlightedBytes: [Range<UInt64>] = []

    /// Highlights the supplied sorted ranges.
    public func highlight(_ ranges: [Range<UInt64>]) {
        highlightedBytes = ranges
        content?.highlight(ranges)
    }

    /// Reads up to the search pattern limit from the selected bytes off the main actor.
    public func selectedTextForFind(
        completion: @escaping @MainActor (Result<String, any Error>) -> Void
    ) {
        guard let content else { return }
        let selected = textView.selectedBytes
        guard !selected.isEmpty else { return }
        content.searchText(of: selected, completion: completion)
    }

    /// Selects a search match and reveals its position.
    public func selectSearchMatch(_ range: Range<UInt64>) {
        showSelection(range)
        textView.reveal(range.lowerBound)
    }

    /// Brings a selection made elsewhere to the top, which a followed text then keeps to,
    /// unlike a `place` that only says where the view already was.
    public func showSelection(_ range: Range<UInt64>) {
        staysAtEnd = false
        place = LargeTextPlace(selectedBytes: range, topByte: range.lowerBound)
    }

    /// Setting it before the text has been read says where that opens.
    public var place: LargeTextPlace {
        get {
            let current = currentPlace
            return LargeTextPlace(selectedBytes: current.selection.range, topByte: current.topByte)
        }
        set {
            cancelLineJump()
            dropTopLookup()
            let selection = VirtualTextSelection(
                anchor: newValue.selectedBytes.lowerBound,
                head: newValue.selectedBytes.upperBound)
            kept = Place(selection: selection, topByte: newValue.topByte)
            viewIfLoaded?.window?.invalidateRestorableState()
            guard textView.content != nil else { return }
            textView.selection = selection.clamped(to: textView.textBounds)
            scroll(toByte: newValue.topByte)
        }
    }

    /// As `LargeTextPlace`, but knowing which end of the selection moves.
    private struct Place {
        let selection: VirtualTextSelection
        let topByte: UInt64
    }

    /// Moves on when the view is taken elsewhere, so that a late `lookUpTop` leaves it.
    private var topLookup = 0

    let banner = LargeTextBanner()
    let textView: VirtualTextView
    private let reader: LargeTextReader
    private let caretLookup = LargeTextCaretLookup()
    private let lineJump = LargeTextLineJump()
    /// The reading the surface shows; nil while another is being made.
    private var content: LargeTextContent? { textView.content as? LargeTextContent }
    /// Where the next content opens; while one is shown, the view holds the place.
    private var kept = Place(selection: .caret(at: 0), topByte: 0)
    /// The length of the last version asked for, which an append starts at.
    private var followedLength: UInt64?

    public convenience init() {
        self.init(reader: LargeTextReader())
    }

    /// Supplies the indexer that scans this viewer's snapshots. Do not share it with another
    /// viewer: starting another run cancels this viewer's indexing.
    public convenience init(indexer: BackgroundLineIndexer) {
        self.init(reader: LargeTextReader(indexer: indexer))
    }

    /// The arguments stand in for the reader and the shaping queue in tests.
    init(reader: LargeTextReader, shapingQueue: DispatchQueue? = nil) {
        self.reader = reader
        textView = VirtualTextView(shapingQueue: shapingQueue)
        super.init(nibName: nil, bundle: nil)
        reader.onContentChange = { [weak self] in self?.showContent() }
        reader.onContentExtension = { [weak self] in self?.extendContent($0) }
        reader.onProgressChange = { [weak self] in self?.showProgress() }
        caretLookup.onAnswer = { [weak self] in self?.show($0) }
        lineJump.onEnd = { [weak self] in self?.finishLineJump($0) }
        textView.onUserNavigation = { [weak self] in
            self?.cancelLineJump()
            // A blank view has nowhere to go.
            if self?.textView.content != nil { self?.dropTopLookup() }
            self?.viewIfLoaded?.window?.invalidateRestorableState()
            // Looked at on the next turn, once the view has moved.
            self?.isNavigationUnseen = true
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lookAtNavigation() } }
        }
        // A paused view that a resize leaves showing the end is at the end.
        textView.onResize = { [weak self] in
            if self?.isAtTextEnd == true { self?.trackEnd() }
        }
        textView.onSelectionChange = { [weak self] _ in self?.selectionDidChange() }
        textView.onCopyRefusal = { [weak self] in self?.status.copyRefusal = $0 }
        textView.onReadFailure = { [weak self] in
            self?.status.readFailure = $0.localizedDescription
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func loadView() {
        let container = NSView()
        for subview in [banner, textView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: container.topAnchor),
            textView.topAnchor.constraint(equalTo: banner.bottomAnchor),
            textView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
    }

    /// Shows `version` read as `encoding`, or as its start suggests when nil, at the current
    /// place. The surface is blank until that text is made: the last one is no longer the
    /// file's.
    public func read(_ version: LargeTextVersion, as encoding: TextEncoding?) {
        // While there is a view to look at: another lineage blanks it.
        lookAtNavigation()
        // A view still blank has not been taken anywhere since an earlier reading asked.
        if content != nil { dropTopLookup() }
        kept = currentPlace
        highlightedBytes = []
        // An appended version keeps the text on screen until it is ready.
        if !reader.isAppend(version) {
            lookUpTop()
            textView.content = nil
            caretLookup.cancel()
            lineJump.cancel()
            status = LargeTextStatus()
        } else {
            content?.highlight([])
        }
        let before = followedLength
        followedLength = version.snapshot.length
        let isAppend = reader.isAppend(version)
        reader.read(version, as: encoding)
        if reader.readsReplacement {
            textView.newRows.reset()
        } else if followsEnd, isAppend, let before, version.snapshot.length > before {
            textView.newRows.append(before..<version.snapshot.length)
        }
    }

    /// Ends the reading and indexing, for when the viewer is left. `read` takes it up again.
    public func stop() {
        cancelLineJump()
        reader.stop()
    }

    /// Puts the caret at `target`, clamped to the text and to its line, scrolls to it and
    /// gives the surface the keyboard at once. A line not indexed yet is jumped to when it
    /// is (`status.awaitedLine`), unless a click, scroll, key, Escape, `read`, `stop` or
    /// setting `place` comes first, or indexing fails short of it.
    public func goToLine(_ target: LineColumn) {
        // Now and not on arrival, so that Escape reaches the surface and a late jump takes
        // the keyboard from nothing.
        view.window?.makeFirstResponder(textView)
        lineJump.start(to: target)
        advanceLineJump()
    }

    /// Looks for the awaited line in what there is of the text by now.
    private func advanceLineJump() {
        if let content {
            lineJump.look(in: content, isIndexingOver: reader.failure != nil)
        } else if reader.failure != nil {
            lineJump.cancel()
        }
        status.awaitedLine = awaitedLine
    }

    /// Of the jump's line, while the index has not found it.
    private var awaitedLine: Int? {
        guard let line = lineJump.target?.line else { return nil }
        guard let extent = content?.extent else { return line }
        return extent.isComplete || extent.lineCount >= line ? nil : line
    }

    private func finishLineJump(_ result: Result<UInt64?, any Error>) {
        status.awaitedLine = nil
        switch result {
        case .success(let caret?):
            staysAtEnd = false
            dropTopLookup()
            textView.selection = .caret(at: caret)
            textView.reveal(caret)
        case .success(nil):
            // Indexing failed short of the line, which `status.readFailure` already says.
            break
        case .failure(let error):
            status.readFailure = error.localizedDescription
        }
    }

    private func cancelLineJump() {
        lineJump.cancel()
        status.awaitedLine = nil
    }

    /// A row scrolled to but not read yet says no byte, leaving `currentPlace` with an
    /// older one. Before such a view is blanked, asks its text for the byte.
    private func lookUpTop() {
        guard let content, let viewport = textView.viewport,
            viewport.visibleRows.first.flatMap(\.self) == nil,
            viewport.scroll.anchoredStart == nil, let row = viewport.scroll.topRow
        else { return }
        let lookup = topLookup
        content.rows(row..<row + 1, pinned: nil) { [weak self] result in
            // A text that can no longer be read leaves the older place.
            guard let self, lookup == topLookup, case .success(let rows) = result,
                let top = rows.first?.bytes?.lowerBound
            else { return }
            kept = Place(selection: kept.selection, topByte: top)
            viewIfLoaded?.window?.invalidateRestorableState()
            // The new text may have opened at the older place by now.
            if !staysAtEnd { scroll(toByte: top) }
        }
    }

    private func dropTopLookup() {
        topLookup += 1
    }

    private var currentPlace: Place {
        guard let viewport = textView.viewport else { return kept }
        let shownTop = viewport.visibleRows.first.flatMap(\.self)?.bytes?.lowerBound
        return Place(
            selection: textView.selection,
            topByte: shownTop ?? viewport.scroll.anchoredStart ?? kept.topByte)
    }

    private func showContent() {
        textView.content = reader.content
        guard reader.content != nil else { return }
        textView.selection = kept.selection.clamped(to: textView.textBounds)
        // A new content is at the start already, on exact rows if it is indexed.
        if followsEnd && (reader.readsReplacement || staysAtEnd) {
            staysAtEnd = true
            textView.scrollToTextEnd()
        } else if kept.topByte > textView.textBounds.lowerBound {
            scroll(toByte: kept.topByte)
        }
    }

    private func extendContent(_ extend: () -> Void) {
        // Before the text grows, or a view left at the end would not look it.
        lookAtNavigation()
        extend()
        if staysAtEnd { textView.scrollToTextEnd() }
    }

    private func lookAtNavigation() {
        guard isNavigationUnseen else { return }
        isNavigationUnseen = false
        trackEnd()
    }

    private func trackEnd() {
        if followsEnd { staysAtEnd = textView.isAtTextEnd }
    }

    private func showProgress() {
        if let failure = reader.failure { status.readFailure = failure.localizedDescription }
        advanceLineJump()
        guard content != nil else { return }
        status.encoding = reader.encoding
        // No ending found yet says nothing of the file's; a whole text without one is LF.
        let endings = reader.lineEndings
        status.lineEndings = reader.isComplete || endings != LineEndingCounts() ? endings : nil
        let hasEnded = reader.isComplete || reader.failure != nil
        status.indexingFraction = hasEnded ? nil : reader.scannedFraction
        describeSelection()
    }

    private func selectionDidChange() {
        viewIfLoaded?.window?.invalidateRestorableState()
        status.copyRefusal = nil
        let selected = textView.selectedBytes
        status.selection =
            selected.isEmpty ? nil : LargeTextStatus.Selection(byteCount: UInt64(selected.count))
        // Asked afresh even for the same bytes, as their count has just been dropped.
        caretLookup.cancel()
        describeSelection()
    }

    private func describeSelection() {
        guard let content else { return }
        let selected = textView.selectedBytes
        if !content.extent.isNumbered(selected.lowerBound) { status.position = .pending }
        caretLookup.look(at: selected, in: content)
    }

    private func show(_ report: Result<LargeTextCaretReport, any Error>) {
        switch report {
        case .success(let report):
            status.position = report.position
            status.selection = report.selection
        case .failure(let error):
            status.position = nil
            status.readFailure = error.localizedDescription
        }
    }

    private func scroll(toByte byte: UInt64) {
        textView.viewport?.move { $0.jump(toByte: byte) }
    }
}
