import AppKit
import TwinPanesCore

/// The line-number strip beside the text view (D71, docs/spec/editors.md#editable-text-mode).
///
/// Numbers come from the text layout fragments in the visible rect and the `LineStarts`
/// index, so drawing costs the visible lines, not the file. It only reads
/// `textLayoutManager`: touching `layoutManager` would switch the view to TextKit 1.
@MainActor
final class LineNumberRuler: NSRulerView {
    /// The index the numbers come from; nil while no text is loaded, so nothing is drawn.
    var lineStarts: LineStarts? {
        get { shownLineStarts }
        set {
            shownLineStarts = newValue
            ruleThickness = LineNumbering.thickness(forLineCount: newValue?.lineCount ?? 1)
            needsDisplay = true
        }
    }

    var gutterTextColor: NSColor = .secondaryLabelColor {
        didSet {
            guard gutterTextColor != oldValue else { return }
            needsDisplay = true
        }
    }

    var gutterBackgroundColor: NSColor = .windowBackgroundColor {
        didSet {
            guard gutterBackgroundColor != oldValue else { return }
            needsDisplay = true
        }
    }

    private var shownLineStarts: LineStarts?

    /// Lets go of the index so its owner can edit its own copy in place; set `lineStarts`
    /// again right after.
    func releaseLineStarts() { shownLineStarts = nil }

    /// How many layout fragments the last `visibleLabels()` walked, to show that the work
    /// follows the visible lines and not the file.
    private(set) var enumeratedFragmentCount = 0

    private weak var textView: NSTextView?

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = LineNumbering.thickness(forLineCount: 1)
        // Since macOS 14 views don't clip to their bounds: unclipped, the opaque ruler
        // painted over the text beside it (spike finding).
        clipsToBounds = true
        redrawOnScrollingAndLayout(of: textView, in: scrollView)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func redrawOnScrollingAndLayout(of textView: NSTextView, in scrollView: NSScrollView) {
        scrollView.contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        for (name, object) in [
            (NSView.boundsDidChangeNotification, scrollView.contentView as AnyObject),
            (NSView.frameDidChangeNotification, textView),
            (NSText.didChangeNotification, textView),
        ] {
            center.addObserver(self, selector: #selector(contentMoved), name: name, object: object)
        }
    }

    @objc private func contentMoved(_ notification: Notification) { needsDisplay = true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// The numbers of the lines in the visible rect, from the text layout fragments there.
    func visibleLabels() -> [LineNumberLabel] {
        enumeratedFragmentCount = 0
        guard let textView, let lineStarts, let layout = textView.textLayoutManager,
            let content = layout.textContentManager
        else { return [] }
        let visible = textView.visibleRect
        let origin = textView.textContainerOrigin
        let top = CGPoint(x: 0, y: max(0, visible.minY - origin.y))
        let start =
            layout.textLayoutFragment(for: top)?.rangeInElement.location
            ?? layout.documentRange.location
        var fragments: [LayoutFragmentStart] = []
        var reachedEnd = true
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY + origin.y > visible.maxY {
                reachedEnd = false
                return false
            }
            enumeratedFragmentCount += 1
            fragments.append(
                LayoutFragmentStart(
                    unit: content.offset(
                        from: content.documentRange.location,
                        to: fragment.rangeInElement.location),
                    minY: convert(NSPoint(x: 0, y: frame.minY + origin.y), from: textView).y,
                    firstLineHeight: fragment.textLineFragments.first?.typographicBounds.height
                        ?? frame.height))
            return true
        }
        if reachedEnd, let emptyLastLine = emptyLastLineStart(after: fragments, in: lineStarts) {
            fragments.append(emptyLastLine)
        }
        return LineNumbering.labels(for: fragments, in: lineStarts)
    }

    /// TextKit 2 makes no layout fragment for an empty last line (an empty file, or text
    /// that ends with a line ending); its position is the insertion point's at the end.
    private func emptyLastLineStart(
        after fragments: [LayoutFragmentStart], in lineStarts: LineStarts
    ) -> LayoutFragmentStart? {
        guard let textView, let layout = textView.textLayoutManager,
            let textLength = textView.textStorage?.length,
            lineStarts.lineStart(of: lineStarts.lineCount - 1) == textLength,
            fragments.last?.unit != textLength
        else { return nil }
        let end = layout.documentRange.endLocation
        var frame: CGRect?
        layout.enumerateTextSegments(
            in: NSTextRange(location: end), type: .standard, options: [.upstreamAffinity]
        ) { _, segmentFrame, _, _ in
            frame = segmentFrame
            return false
        }
        guard let frame else { return nil }
        let origin = textView.textContainerOrigin
        guard frame.minY + origin.y <= textView.visibleRect.maxY else { return nil }
        return LayoutFragmentStart(
            unit: textLength,
            minY: convert(NSPoint(x: 0, y: frame.minY + origin.y), from: textView).y,
            firstLineHeight: frame.height)
    }

    // Overriding `draw` and not `drawHashMarksAndLabels(in:)`: the spike's display never
    // reached the latter.
    override func draw(_ dirtyRect: NSRect) {
        let step = StepTiming.start("draw line numbers")
        defer { step?.end() }
        gutterBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: LineNumbering.digitFont, .foregroundColor: gutterTextColor,
        ]
        for label in visibleLabels() {
            let text = String(label.number) as NSString
            let size = text.size(withAttributes: attributes)
            let centering = (label.height - size.height) / 2
            let origin = NSPoint(
                x: bounds.maxX - LineNumbering.trailingPadding - size.width,
                y: isFlipped ? label.minY + centering : label.minY - label.height + centering)
            text.draw(at: origin, withAttributes: attributes)
        }
    }
}
