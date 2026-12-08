/// Where the virtualized text surface is scrolled to (`docs/plans/M9b.md`, D-e): like the
/// hex view's, a `Double` pixel offset into the exact rows. The scroller stands for the
/// whole text even while only a prefix of it has rows.
struct VirtualTextScrollState: Equatable, Sendable {
    private(set) var extent: VirtualTextExtent
    let rowHeight: Double
    private(set) var viewHeight: Double
    /// Pixels from the top of the first row.
    private var offset: Double = 0

    init(extent: VirtualTextExtent, rowHeight: Double, viewHeight: Double) {
        self.extent = extent
        self.rowHeight = max(1, rowHeight)
        self.viewHeight = max(0, viewHeight)
    }

    /// The first row at least partly in view.
    var topRow: UInt64 {
        extent.rowCount == 0 ? 0 : min(UInt64(offset / rowHeight), extent.rowCount - 1)
    }

    /// How far the top row is scrolled up out of view.
    var topRowInset: Double { offset - Double(topRow) * rowHeight }

    /// How many rows are at least partly in view when the text fills it.
    var visibleRowCapacity: Int {
        max(1, Int(((topRowInset + viewHeight) / rowHeight).rounded(.up)))
    }

    var visibleRows: Range<UInt64> {
        topRow..<min(extent.rowCount, topRow + UInt64(visibleRowCapacity))
    }

    /// Scroller knob position, 0 to 1.
    var knobValue: Double { maxEstimatedOffset > 0 ? offset / maxEstimatedOffset : 0 }

    /// Scroller knob size as a fraction of the track.
    var knobProportion: Double {
        estimatedHeight > 0 ? min(1, viewHeight / estimatedHeight) : 1
    }

    mutating func setViewHeight(_ height: Double) {
        viewHeight = max(0, height)
        setOffset(offset)
    }

    /// Takes what has been indexed since.
    mutating func update(_ extent: VirtualTextExtent) {
        self.extent = extent
        setOffset(offset)
    }

    mutating func scroll(by pixels: Double) { setOffset(offset + pixels) }

    mutating func setKnobValue(_ value: Double) {
        setOffset((min(max(0, value), 1) * maxEstimatedOffset).rounded())
    }

    private var maxOffset: Double {
        max(0, Double(extent.rowCount) * rowHeight - viewHeight)
    }

    private var estimatedHeight: Double { Double(extent.estimatedRowCount) * rowHeight }

    private var maxEstimatedOffset: Double { max(0, estimatedHeight - viewHeight) }

    private mutating func setOffset(_ value: Double) { offset = min(max(0, value), maxOffset) }
}
