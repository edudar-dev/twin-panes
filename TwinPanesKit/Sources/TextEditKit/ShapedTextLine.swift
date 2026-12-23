import AppKit
import CoreText

/// A row shaped for drawing and hit-testing. `CTLine` and `CTRun` aren't `Sendable`, but
/// they are immutable and so is this value, so it may cross from the shaping queue to the
/// main actor.
struct ShapedTextLine: @unchecked Sendable {
    /// A glyph run, so drawing can pick the visible ones and color each (D-f).
    struct Run {
        let glyphs: CTRun
        /// Typographic extent from the line's origin; a combining mark may reach outside.
        let xExtent: Range<CGFloat>
        /// Nil for text of the ordinary color.
        let role: VirtualTextColorRole?
    }

    /// Between tab stops. The default paragraph style stops after twelve, and later tabs
    /// would take no room.
    static let tabInterval: CGFloat = 28

    let line: CTLine
    /// What was shaped: a row that grew keeps its id.
    let sourceText: String
    /// Left to right, which for bidirectional text is not the order of the string.
    let runs: [Run]
    /// The row's highlighted units, as last measured.
    private(set) var highlightedUnits: [Range<Int>] = []
    /// Where those lie from the line's origin: ascending, none touching another.
    private(set) var highlightExtents: [Range<CGFloat>] = []
    /// Estimated heap use, for the cache's budget.
    var byteCost: Int {
        let ranges = highlightedUnits.count + highlightExtents.count
        return shapedByteCost + ranges * MemoryLayout<Range<CGFloat>>.stride
    }
    private let shapedByteCost: Int

    /// How far the row reaches from its origin.
    var width: CGFloat { runs.last?.xExtent.upperBound ?? 0 }

    /// Pure computation that scales with the row: call it off the main actor.
    init(_ row: VirtualTextRow, font: NSFont) {
        sourceText = row.text
        let tabs = NSMutableParagraphStyle()
        tabs.tabStops = []
        tabs.defaultTabInterval = Self.tabInterval
        let text = NSMutableAttributedString(
            string: row.text,
            attributes: [
                .font: font, .paragraphStyle: tabs,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
        for span in row.spans {
            let units = span.units.clamped(to: 0..<text.length)
            text.addAttribute(.virtualTextColorRole, value: span.role, range: NSRange(units))
            if span.role == .syntax(.header) {
                let boldDescriptor = font.fontDescriptor.withSymbolicTraits(.bold)
                let bold = NSFont(descriptor: boldDescriptor, size: font.pointSize) ?? font
                text.addAttribute(.font, value: bold, range: NSRange(units))
            }
        }
        let line = CTLineCreateWithAttributedString(text)
        let runs = (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map(Run.init)
        self.line = line
        self.runs = runs
        shapedByteCost =
            Self.baseByteCost + text.length * Self.byteCostPerUnit
            + runs.count * Self.byteCostPerRun
        highlight(row)
    }

    /// Takes `row`'s highlights and measures where they lie, without shaping again. `row`
    /// is the one the line was shaped from, or another of its `id`. Scales with the row:
    /// call it off the main actor.
    mutating func highlight(_ row: VirtualTextRow) {
        highlightedUnits = row.highlights
        highlightExtents = Self.extents(of: row.highlights, in: line, text: row.text)
    }

    // Fitted to the heap per row measured by the step 0 spike (docs/archive/plans/M9b.md).
    private static let baseByteCost = 1024
    private static let byteCostPerUnit = 40
    private static let byteCostPerRun = 1024
}

extension ShapedTextLine.Run {
    fileprivate init(_ run: CTRun) {
        var origin = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &origin)
        let width = CTRunGetTypographicBounds(run, CFRange(), nil, nil, nil)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        glyphs = run
        xExtent = origin.x..<origin.x + max(0, width)
        role = attributes[NSAttributedString.Key.virtualTextColorRole] as? VirtualTextColorRole
    }
}

extension NSAttributedString.Key {
    fileprivate static let virtualTextColorRole = Self("TwinPanesVirtualTextColorRole")
}
