import AppKit

/// Keeps the rows around a scroll position loaded from a `VirtualTextContent` and shaped.
/// One viewport shows one content: another takes a new viewport, with its own cache, shaper
/// and scroll state, so that late results of the old one go nowhere.
@MainActor
final class VirtualTextViewport {
    private enum LoadedRows {
        case numbered(from: UInt64, pinned: VirtualTextRowPosition?, rows: [VirtualTextRow])
        case window(VirtualTextWindowRows)

        var rows: [VirtualTextRow] {
            switch self {
            case .numbered(_, _, let rows): rows
            case .window(let fetched): fetched.rows
            }
        }
    }

    private enum RowRequest: Equatable {
        case numbered(Range<UInt64>, pinned: VirtualTextRowPosition?)
        case window(around: UInt64, before: Int, after: Int)
    }

    let lines = ShapedLineCache()
    private(set) var scroll: VirtualTextScrollState
    /// Called when what there is to draw may have changed.
    var onChange: (@MainActor () -> Void)?
    var onReadFailure: (@MainActor (any Error) -> Void)?
    private let content: any VirtualTextContent
    private let shaper: VirtualTextLineShaper
    private let wrapping: VirtualTextRowWrapper
    private(set) var wrapWidth: CGFloat?
    private var layoutGeneration = 0
    private var loaded: LoadedRows?
    /// One request at a time, so a slow volume never has more than one to catch up on.
    private var isLoading = false
    /// Not to be asked again until the extent or view changes: it failed or fell short.
    private var unmetRequest: RowRequest?
    private var declinedLock: UInt64?
    /// Tracks highlight and line-label changes so visible rows can be refreshed in place.
    private var rowRevisions = 0
    private var loadedRevision = 0

    /// Opens at the start of the text, on exact rows if the whole text is indexed. Nothing is
    /// requested before the first `move`.
    init(
        content: any VirtualTextContent, font: NSFont, rowHeight: Double,
        shapingQueue: DispatchQueue? = nil
    ) {
        self.content = content
        wrapping = VirtualTextRowWrapper(font: font, queue: shapingQueue)
        if let shapingQueue {
            shaper = VirtualTextLineShaper(font: font, cache: lines, queue: shapingQueue)
        } else {
            shaper = VirtualTextLineShaper(font: font, cache: lines)
        }
        scroll = VirtualTextScrollState(
            extent: content.extent, rowHeight: rowHeight, viewHeight: 0)
        // A scroll state starts on exact rows; until the index is done the start of the text
        // may have none, so it is shown by byte.
        if !scroll.extent.isComplete { scroll.jump(toByte: scroll.extent.textBytes.lowerBound) }
        content.onExtentChange = { [weak self] in
            guard let self else { return }
            let extent = self.content.extent
            move { $0.update(extent) }
        }
        content.onHighlightsChange = { [weak self] in
            guard let self else { return }
            rowRevisions += 1
            unmetRequest = nil
            // With nothing loaded, the first request brings them.
            if loaded != nil { loadMissingRows() }
        }
    }

    /// Reflows the loaded content at the given width, preserving a byte anchor.
    func setWrapWidth(_ width: CGFloat?, anchoredAt byte: UInt64? = nil) {
        let anchor = byte ?? topByte
        // The row delivery calls onChange so the view can retry with the exact row's byte.
        guard anchor != nil || !isLoading else { return }
        wrapWidth = width
        layoutGeneration += 1
        loaded = nil
        unmetRequest = nil
        declinedLock = nil
        scroll.setWrapping(width != nil, anchoredAt: anchor ?? scroll.extent.textBytes.lowerBound)
        loadMissingRows()
        onChange?()
    }

    var topByte: UInt64? {
        visibleRows.first.flatMap { $0 }?.bytes?.lowerBound
            ?? scroll.anchoredStart ?? scroll.topRow.flatMap { content.byteStart(of: $0) }
    }

    /// The rows in view from the top one down; nil for one still to be loaded.
    var visibleRows: [VirtualTextRow?] {
        switch (scroll.anchor, loaded) {
        case (.exact, .numbered(let first, _, let rows)):
            return (scroll.visibleRows ?? 0..<0).map { number in
                number >= first && number - first < rows.count ? rows[Int(number - first)] : nil
            }
        case (.byte(let byte, _), .window(let fetched)):
            guard let top = fetched.window.rowStarts.firstIndex(of: byte) else { return [] }
            return Array(fetched.rows.dropFirst(top).prefix(scroll.visibleRowCapacity))
        default:
            return []
        }
    }

    /// The rows kept shaped: those in view and the margin around them.
    var loadedRows: [VirtualTextRow] { loaded?.rows ?? [] }

    /// Scrolls or resizes, then loads whatever the new position is missing.
    func move(_ change: (inout VirtualTextScrollState) -> Void) {
        var next = scroll
        change(&next)
        if next.extent != scroll.extent || next.viewHeight != scroll.viewHeight {
            unmetRequest = nil
            declinedLock = nil
        }
        if next.extent != scroll.extent {
            refreshLabels(in: loadedRows, extent: next.extent)
        }
        scroll = next
        // A jump forgets the scroll state's rows; those loaded may still hold its target.
        if case .window(let fetched) = loaded { scroll.load(fetched.window) }
        loadMissingRows()
        onChange?()
    }

    private func refreshLabels(in rows: [VirtualTextRow], extent: VirtualTextExtent) {
        guard wrapWidth != nil,
            rows.contains(where: {
                $0.label == .pending && $0.bytes.map { extent.isNumbered($0.lowerBound) } == true
            })
        else { return }
        rowRevisions += 1
    }

    private func loadMissingRows() {
        guard !isLoading, scroll.viewHeight > 0 else { return }
        if let byte = scroll.byteToLock, byte != declinedLock {
            lockIn(byte)
        } else if let request = missingRows(in: scroll), request != unmetRequest {
            let changes = rowRevisions
            let extent = scroll.extent
            fetch(request) { viewport, fetched in
                if let fetched {
                    if extent != viewport.scroll.extent {
                        viewport.refreshLabels(in: fetched.rows, extent: viewport.scroll.extent)
                    }
                    viewport.showIfStillWanted(fetched, after: changes)
                }
                if viewport.rowRevisions == changes,
                    viewport.missingRows(in: viewport.scroll) == request
                {
                    viewport.unmetRequest = request
                }
            }
        }
    }

    /// What `state` needs that isn't loaded: a view's margin each way is asked for, and
    /// asked again once less than half of it is left.
    private func missingRows(in state: VirtualTextScrollState) -> RowRequest? {
        let view = state.visibleRowCapacity
        let isCurrent = loadedRevision == rowRevisions
        let spare = view / 2
        switch state.anchor {
        case .exact(_, let pinnedStart):
            guard let visible = state.visibleRows, !visible.isEmpty else { return nil }
            func widened(by count: Int) -> Range<UInt64> {
                let below = visible.lowerBound - min(visible.lowerBound, UInt64(count))
                return below..<min(state.extent.rowCount, visible.upperBound + UInt64(count))
            }
            let pinned = pinnedStart.map {
                VirtualTextRowPosition(number: visible.lowerBound, start: $0)
            }
            let needed = widened(by: spare)
            if isCurrent, case .numbered(let first, let shownPinned, let rows) = loaded,
                shownPinned == pinned, first <= needed.lowerBound,
                needed.upperBound <= first + UInt64(rows.count)
            {
                return nil
            }
            return .numbered(widened(by: view), pinned: pinned)
        case .byte(let byte, _):
            if isCurrent, case .window(let fetched) = loaded,
                let top = fetched.window.rowStarts.firstIndex(of: byte),
                top >= spare || fetched.window.rowStarts.first == state.extent.textBytes.lowerBound,
                fetched.window.rowStarts.count - top >= view + spare
                    || fetched.window.end == state.extent.textBytes.upperBound
            {
                return nil
            }
            return .window(around: byte, before: view, after: 2 * view)
        }
    }

    private func fetch(
        _ request: RowRequest,
        then finish: @escaping @MainActor @Sendable (VirtualTextViewport, LoadedRows?) -> Void
    ) {
        isLoading = true
        let generation = layoutGeneration
        let deliver: @MainActor @Sendable (Result<LoadedRows, any Error>) -> Void = {
            [weak self] result in
            guard let self else { return }
            isLoading = false
            guard generation == layoutGeneration else {
                loadMissingRows()
                return
            }
            switch result {
            case .success(let fetched):
                finish(self, fetched)
            case .failure(let error):
                onReadFailure?(error)
                finish(self, nil)
            }
            loadMissingRows()
            onChange?()
        }
        switch request {
        case .numbered(let numbers, let pinned):
            content.rows(numbers, pinned: pinned) { result in
                deliver(
                    result.map { .numbered(from: numbers.lowerBound, pinned: pinned, rows: $0) })
            }
        case .window(let byte, let before, let after):
            let width = wrapWidth
            content.rows(around: byte, before: before, after: after) { [weak self] result in
                guard let self else { return }
                if case .success(let rows) = result, let width, generation == layoutGeneration {
                    wrapping.wrap(rows, around: byte, before: before, after: after, width: width) {
                        deliver(.success(.window($0)))
                    }
                } else {
                    deliver(result.map { .window($0) })
                }
            }
        }
    }

    /// Drops an answer for a position the view has since left.
    private func showIfStillWanted(_ fetched: LoadedRows, after changes: Int) {
        switch fetched {
        case .window(let answer):
            scroll.load(answer.window)
            // Rows asked again for their highlights leave the scroll state as it was.
            guard case .byte(let top, _) = scroll.anchor, answer.window.rowStarts.contains(top)
            else { return }
        case .numbered(let first, _, let rows):
            guard let visible = scroll.visibleRows,
                visible.overlaps(first..<first + UInt64(rows.count))
            else { return }
        }
        show(fetched, after: changes)
    }

    /// Moves to exact rows, fetching them first so the text on screen never blanks.
    private func lockIn(_ byte: UInt64) {
        isLoading = true
        let generation = layoutGeneration
        content.locate(byte) { [weak self] result in
            guard let self else { return }
            isLoading = false
            guard generation == layoutGeneration else {
                loadMissingRows()
                return
            }
            var locked = scroll
            let position: VirtualTextRowPosition?
            switch result {
            case .success(let found):
                position = found
            case .failure(let error):
                onReadFailure?(error)
                position = nil
            }
            if let position {
                locked.lockIn(byte, row: position.number, rowStart: position.start)
            }
            guard let position, locked != scroll, let request = missingRows(in: locked) else {
                // Waits for the index; a byte the view has left is not declined.
                if scroll.byteToLock == byte { declinedLock = byte }
                loadMissingRows()
                return
            }
            let changes = rowRevisions
            fetch(request) { viewport, fetched in
                var current = viewport.scroll
                current.lockIn(byte, row: position.number, rowStart: position.start)
                if let fetched, current != viewport.scroll {
                    viewport.scroll = current
                    viewport.show(fetched, after: changes)
                }
                if viewport.scroll.byteToLock == byte { viewport.declinedLock = byte }
            }
        }
    }

    private func show(_ fetched: LoadedRows, after changes: Int) {
        loaded = fetched
        loadedRevision = changes
        lines.protect(Set(fetched.rows.map(\.id)))
        // Only the main actor loads `self`, so it is never released on the shaping queue.
        let redraw: @MainActor @Sendable () -> Void = { [weak self] in self?.onChange?() }
        // Every row still wanted, those in view first: this supersedes the last request.
        shaper.shape(visibleRows.compactMap(\.self) + fetched.rows) {
            DispatchQueue.main.async { MainActor.assumeIsolated { redraw() } }
        }
    }
}
