/// Where the virtualized text surface is scrolled to (D77, docs/spec/editors.md#read-only-large-text-viewer): like the
/// hex view's, a `Double` pixel offset into the exact rows, or past them a byte whose rows
/// the content cuts on the spot. The scroller stands for the whole text either way.
struct VirtualTextScrollState: Equatable, Sendable {
    /// What the top of the view is held by.
    enum Anchor: Equatable, Sendable {
        /// Pixels from the top of the first exact row. `pinnedStart` is set when the top
        /// row is shown from a byte inside it, as it was before the index reached it.
        case exact(offset: Double, pinnedStart: UInt64?)
        /// The row starting at this byte, past what was indexed when it was jumped to,
        /// scrolled `inset` pixels out of view.
        case byte(UInt64, inset: Double)
    }

    private(set) var extent: VirtualTextExtent
    let rowHeight: Double
    private(set) var viewHeight: Double
    private(set) var anchor = Anchor.exact(offset: 0, pinnedStart: nil)
    /// The rows around the byte anchor, once the content has cut them.
    private var window: VirtualTextRowWindow?
    private var wrapsRows = false

    init(extent: VirtualTextExtent, rowHeight: Double, viewHeight: Double) {
        self.extent = extent
        self.rowHeight = max(1, rowHeight)
        self.viewHeight = max(0, viewHeight)
    }

    /// The first exact row at least partly in view; nil while a byte anchor holds the top.
    var topRow: UInt64? {
        guard case .exact(let offset, _) = anchor else { return nil }
        return row(at: offset)
    }

    /// The byte the visible rows are cut from; nil where the exact rows apply.
    var anchoredStart: UInt64? {
        switch anchor {
        case .exact(_, let pinnedStart): pinnedStart
        case .byte(let byte, _): byte
        }
    }

    /// How far the top row is scrolled up out of view.
    var topRowInset: Double {
        switch anchor {
        case .exact(let offset, _): offset - Double(row(at: offset)) * rowHeight
        case .byte(_, let inset): inset
        }
    }

    /// How many rows are at least partly in view when the text fills it.
    var visibleRowCapacity: Int {
        max(1, Int(((topRowInset + viewHeight) / rowHeight).rounded(.up)))
    }

    /// Nil while a byte anchor holds the top.
    var visibleRows: Range<UInt64>? {
        topRow.map { $0..<min(extent.rowCount, $0 + UInt64(visibleRowCapacity)) }
    }

    /// Scroller knob position, 0 to 1.
    var knobValue: Double {
        switch anchor {
        case .exact(let offset, _):
            return maxEstimatedOffset > 0 ? offset / maxEstimatedOffset : 0
        case .byte(let byte, let inset):
            if let window, let top = window.row(holding: byte),
                window.end == extent.textBytes.upperBound,
                Double(top) * rowHeight + inset >= scrollLimit(of: window)
            {
                return 1
            }
            let textLength = max(1, extent.textBytes.count)
            return Double(byte - extent.textBytes.lowerBound) / Double(textLength)
        }
    }

    /// Scroller knob size as a fraction of the track.
    var knobProportion: Double {
        if wrapsRows, let window, let first = window.rowStarts.first, window.end > first {
            let bytesPerRow = Double(window.end - first) / Double(window.rowStarts.count)
            let estimatedRows = Double(extent.textBytes.count) / bytesPerRow
            return min(1, viewHeight / max(rowHeight, estimatedRows * rowHeight))
        }
        return estimatedHeight > 0 ? min(1, viewHeight / estimatedHeight) : 1
    }

    /// Switches the global scroll model while holding the current position in source bytes.
    mutating func setWrapping(_ enabled: Bool, anchoredAt byte: UInt64) {
        wrapsRows = enabled
        jump(toByte: byte)
    }

    /// Shows the text around `byte` without waiting for the index to get there.
    mutating func jump(toByte byte: UInt64) {
        let text = extent.textBytes
        anchor = .byte(min(max(byte, text.lowerBound), text.upperBound), inset: 0)
        window = nil
    }

    /// Takes the rows the content cut around the byte anchor, whose top becomes the start
    /// of the row holding it. Rows that don't hold the anchor are an earlier jump's, and
    /// once the top is on screen so are rows that don't start there.
    mutating func load(_ window: VirtualTextRowWindow) {
        guard case .byte(let byte, let inset) = anchor, let top = window.row(holding: byte),
            byte < window.end || byte == extent.textBytes.upperBound && byte == window.end,
            self.window == nil || window.rowStarts[top] == byte
        else { return }
        self.window = window
        anchor = .byte(window.rowStarts[top], inset: inset)
        scrollWindow(by: 0)
    }

    /// The byte anchor the index can now number, for the content to look up.
    var byteToLock: UInt64? {
        guard !wrapsRows, case .byte(let byte, _) = anchor, window != nil,
            extent.isComplete || byte < extent.indexedEnd
        else { return nil }
        return byte
    }

    /// Moves to exact rows once the row holding the anchor `byte` is known to be number
    /// `row`, starting at `rowStart`, without moving the text on screen. Waits until the
    /// index also has the rows to fill the view from there.
    mutating func lockIn(_ byte: UInt64, row: UInt64, rowStart: UInt64) {
        guard byte == byteToLock else { return }
        let offset = Double(row) * rowHeight + topRowInset
        guard offset <= maxOffset || extent.isComplete else { return }
        // Past the frontier a long line's cuts were not known, so the shown one stays.
        let isPinned = byte != rowStart && offset <= maxOffset
        anchor = .exact(offset: min(offset, maxOffset), pinnedStart: isPinned ? byte : nil)
        window = nil
    }

    /// Whether the end of the text is in view, to within a row.
    var isAtTextEnd: Bool {
        switch anchor {
        case .exact(let offset, _):
            return extent.isComplete && offset >= maxOffset - rowHeight
        case .byte(let byte, let inset):
            guard let window else { return byte == extent.textBytes.upperBound }
            guard let top = window.row(holding: byte), window.end == extent.textBytes.upperBound
            else { return false }
            return Double(top) * rowHeight + inset >= scrollLimit(of: window) - rowHeight
        }
    }

    /// Puts the end of the text at the bottom of the view.
    mutating func scrollToTextEnd() {
        if case .exact = anchor, !wrapsRows, extent.isComplete {
            setExactOffset(maxOffset)
        } else {
            jump(toByte: extent.textBytes.upperBound)
        }
    }

    mutating func setViewHeight(_ height: Double) {
        viewHeight = max(0, height)
        scroll(by: 0)
    }

    /// Takes what has been indexed since.
    mutating func update(_ extent: VirtualTextExtent) {
        self.extent = extent
        scroll(by: 0)
    }

    mutating func scroll(by pixels: Double) {
        switch anchor {
        case .exact(let offset, _): setExactOffset(offset + pixels)
        case .byte: scrollWindow(by: pixels)
        }
    }

    /// Past the exact rows this jumps to the byte as far into the text as `value` is into
    /// the track; 1 is the end of the text.
    mutating func setKnobValue(_ value: Double) {
        let fraction = min(max(0, value), 1)
        let offset = (fraction * maxEstimatedOffset).rounded()
        if !wrapsRows && (offset <= maxOffset || extent.isComplete) {
            setExactOffset(offset)
        } else {
            let bytesIn = UInt64(fraction * Double(extent.textBytes.count))
            jump(toByte: extent.textBytes.lowerBound + bytesIn)
        }
    }

    private var maxOffset: Double {
        max(0, Double(extent.rowCount) * rowHeight - viewHeight)
    }

    private var estimatedHeight: Double { Double(extent.estimatedRowCount) * rowHeight }

    private var maxEstimatedOffset: Double { max(0, estimatedHeight - viewHeight) }

    private func row(at offset: Double) -> UInt64 {
        extent.rowCount == 0 ? 0 : min(UInt64(offset / rowHeight), extent.rowCount - 1)
    }

    /// A pinned start lasts while its row stays on top.
    private mutating func setExactOffset(_ value: Double) {
        let offset = min(max(0, value), maxOffset)
        var pinnedStart: UInt64?
        if case .exact(let previous, let pinned) = anchor, row(at: previous) == row(at: offset) {
            pinnedStart = pinned
        }
        anchor = .exact(offset: offset, pinnedStart: pinnedStart)
        window = nil
    }

    /// As far as the loaded rows go: at the end of the text until the last is at the
    /// bottom, elsewhere until the last is on top, for the content to cut more.
    private func scrollLimit(of window: VirtualTextRowWindow) -> Double {
        let count = Double(window.rowStarts.count)
        let isAtTextEnd = window.end == extent.textBytes.upperBound
        return max(0, count * rowHeight - (isAtTextEnd ? viewHeight : rowHeight))
    }

    private mutating func scrollWindow(by pixels: Double) {
        guard case .byte(let byte, let inset) = anchor, let window,
            let top = window.row(holding: byte)
        else { return }
        let offset = min(
            max(0, Double(top) * rowHeight + inset + pixels), scrollLimit(of: window))
        let newTop = min(Int(offset / rowHeight), window.rowStarts.count - 1)
        anchor = .byte(window.rowStarts[newTop], inset: offset - Double(newTop) * rowHeight)
    }
}

/// The rows a content cut around a byte anchor: forwards from it, and some before it to
/// scroll back into. At the end of the text it holds at least a view's worth.
struct VirtualTextRowWindow: Equatable, Sendable {
    /// Ascending.
    let rowStarts: [UInt64]
    /// Where the last of those rows ends.
    let end: UInt64
}

extension VirtualTextRowWindow {
    /// The position in `rowStarts` of the last at or before `byte`.
    fileprivate func row(holding byte: UInt64) -> Int? {
        rowStarts.lastIndex { $0 <= byte }
    }
}
