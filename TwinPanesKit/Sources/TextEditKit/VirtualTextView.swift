import AppKit

/// Read-only virtualized text surface (`docs/plans/M9b.md`, D-c, D-f), after the hex view:
/// window-sized, with a scroller that stands for the whole text.
@MainActor
final class VirtualTextView: NSView {
    /// Another content starts again from the top, in a viewport of its own.
    var content: (any VirtualTextContent)? {
        didSet { showContent() }
    }
    var onReadFailure: (@MainActor (any Error) -> Void)?
    private(set) var viewport: VirtualTextViewport?

    private static var font: NSFont {
        .monospacedSystemFont(ofSize: TextModeViewController.fontSize, weight: .regular)
    }
    private static let rowSpacing = 3.0
    let rowHeight: Double
    private let inset = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 4)
    private static let wheelStepRows = 3.0

    // An NSScroller takes its orientation from the frame it's created with and keeps it.
    let scroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 15, height: 100))
    private let shapingQueue: DispatchQueue?

    init(frame: NSRect = .zero, shapingQueue: DispatchQueue? = nil) {
        self.shapingQueue = shapingQueue
        let font = Self.font
        rowHeight =
            Double(font.ascender - font.descender + font.leading).rounded(.up) + Self.rowSpacing
        super.init(frame: frame)
        // Views don't clip by default; partly scrolled rows would paint outside.
        clipsToBounds = true
        scroller.scrollerStyle = .legacy
        scroller.target = self
        scroller.action = #selector(scrollerMoved(_:))
        addSubview(scroller)
        setAccessibilityRole(.textArea)
        fitToBounds()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    private func showContent() {
        viewport = content.map {
            VirtualTextViewport(
                content: $0, font: Self.font, rowHeight: rowHeight, shapingQueue: shapingQueue)
        }
        viewport?.onChange = { [weak self] in self?.fitToBounds() }
        viewport?.onReadFailure = { [weak self] in self?.onReadFailure?($0) }
        fitToBounds()
    }

    // MARK: Geometry

    private var scrollerWidth: CGFloat {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }

    private var textHeight: Double {
        max(0, Double(bounds.height) - inset.top - inset.bottom)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        fitToBounds()
    }

    /// Places the scroller and tells the viewport how much height is left for rows.
    private func fitToBounds() {
        scroller.frame = NSRect(
            x: bounds.width - scrollerWidth, y: 0, width: scrollerWidth, height: bounds.height)
        let height = textHeight
        if let viewport, viewport.scroll.viewHeight != height {
            // Comes back here through `onChange`, with the heights then equal.
            viewport.move { $0.setViewHeight(height) }
        } else {
            updateScroller()
            needsDisplay = true
        }
    }

    // MARK: Scrolling

    private func updateScroller() {
        let knobProportion = viewport?.scroll.knobProportion ?? 1
        scroller.knobProportion = knobProportion
        scroller.doubleValue = viewport?.scroll.knobValue ?? 0
        scroller.isEnabled = knobProportion < 1
    }

    @objc private func scrollerMoved(_ sender: NSScroller) {
        let part = sender.hitPart
        let value = sender.doubleValue
        viewport?.move { scroll in
            switch part {
            case .decrementPage: scroll.scroll(by: -scroll.viewHeight)
            case .incrementPage: scroll.scroll(by: scroll.viewHeight)
            default: scroll.setKnobValue(value)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let step = event.hasPreciseScrollingDeltas ? 1 : rowHeight * Self.wheelStepRows
        let dy = Double(event.scrollingDeltaY) * step
        guard dy != 0 else { return super.scrollWheel(with: event) }
        viewport?.move { $0.scroll(by: -dy) }
    }
}
