import AppKit

/// Axis of a scrollbar managed by `VirtualScrollers`.
public enum VirtualScrollerAxis: Sendable {
    case vertical
    case horizontal
}

/// `NSScroller` subclass that delegates `.legacy` rendering to AppKit while drawing a
/// translucent pill (and hover track) for `.overlay`, and passing mouse hits through when
/// idle-hidden so clicks reach underlying text or hex cells.
@MainActor
public final class VirtualScroller: NSScroller {
    private static let minimumInteractiveAlpha: CGFloat = 0.01
    private static let trackInnerExpansion: CGFloat = 4
    private static let trackOuterExpansion: CGFloat = 1
    private static let trackMargin: CGFloat = 1

    public override class var isCompatibleWithOverlayScrollers: Bool { true }

    public internal(set) var isOverlayVisible = false
    public internal(set) var isHovered = false
    public internal(set) var isDragging = false

    var onDragChanged: (@MainActor (Bool) -> Void)?

    private let paintView = OverlayScrollerPaintView(frame: .zero)

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        paintView.frame = bounds
        paintView.autoresizingMask = [.width, .height]
        paintView.isHidden = scrollerStyle != .overlay
        addSubview(paintView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public override var scrollerStyle: NSScroller.Style {
        didSet {
            paintView.isHidden = scrollerStyle != .overlay
            refreshOverlayPaint()
        }
    }

    public override var doubleValue: Double {
        didSet { refreshOverlayPaint() }
    }

    public override var knobProportion: CGFloat {
        didSet { refreshOverlayPaint() }
    }

    public override var isEnabled: Bool {
        didSet { refreshOverlayPaint() }
    }

    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        paintView.frame = bounds
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshOverlayPaint()
    }

    public override func draw(_ dirtyRect: NSRect) {
        // `OverlayScrollerPaintView` renders `.overlay`; skip AppKit's scroller draw so it
        // cannot paint beneath or conflict with the adaptive overlay knob and hover track.
        guard scrollerStyle != .overlay else { return }
        super.draw(dirtyRect)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        if scrollerStyle == .overlay
            && (isHidden || !isEnabled || !isOverlayVisible
                || alphaValue <= Self.minimumInteractiveAlpha)
        {
            return nil
        }
        return super.hitTest(point)
    }

    public override func testPart(_ point: NSPoint) -> NSScroller.Part {
        let part = super.testPart(point)
        guard part == .noPart,
            scrollerStyle == .overlay,
            isEnabled,
            isHovered || isDragging
        else { return part }
        let slot = rect(for: .knobSlot)
        guard !slot.isEmpty else { return .noPart }
        let local = convert(point, from: nil)
        let isVertical = bounds.height > bounds.width
        let expandedTrack = Self.expandedTrackRect(slot, bounds: bounds, isVertical: isVertical)
        guard expandedTrack.contains(local) else { return .noPart }
        let mappedLocal =
            isVertical
            ? NSPoint(x: slot.midX, y: local.y)
            : NSPoint(x: local.x, y: slot.midY)
        return super.testPart(convert(mappedLocal, to: nil))
    }

    static func expandedTrackRect(
        _ rect: NSRect, bounds: NSRect, isVertical: Bool
    ) -> NSRect {
        if isVertical {
            let lead = min(Self.trackInnerExpansion, max(0, rect.minX - Self.trackMargin))
            let trail = min(
                Self.trackOuterExpansion,
                max(0, bounds.width - Self.trackMargin - rect.maxX))
            return NSRect(
                x: rect.minX - lead, y: rect.minY,
                width: rect.width + lead + trail, height: rect.height)
        }
        let top = min(Self.trackInnerExpansion, max(0, rect.minY - Self.trackMargin))
        let bottom = min(
            Self.trackOuterExpansion,
            max(0, bounds.height - Self.trackMargin - rect.maxY))
        return NSRect(
            x: rect.minX, y: rect.minY - top,
            width: rect.width, height: rect.height + top + bottom)
    }

    public override func mouseDown(with event: NSEvent) {
        guard scrollerStyle == .overlay else {
            super.mouseDown(with: event)
            return
        }
        onDragChanged?(true)
        super.mouseDown(with: event)
        onDragChanged?(false)
    }

    func refreshOverlayPaint() {
        guard scrollerStyle == .overlay else { return }
        paintView.needsDisplay = true
    }
}

/// Draws the overlay knob and expanded hover track using `VirtualScroller`'s system
/// geometry while passing all mouse hits through to its owning `VirtualScroller`.
@MainActor
private final class OverlayScrollerPaintView: NSView {
    private static let idleKnobAlpha: CGFloat = 0.42
    private static let activeKnobAlpha: CGFloat = 0.58
    private static let activeTrackAlpha: CGFloat = 0.75
    private static let activeTrackBorderAlpha: CGFloat = 0.55
    private static let knobHoverExpansion: CGFloat = 3
    private static let knobMargin: CGFloat = 2
    private static let strokeInset: CGFloat = 0.5

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let scroller = superview as? VirtualScroller,
            scroller.scrollerStyle == .overlay,
            scroller.isEnabled
        else { return }
        let rawKnob = scroller.rect(for: .knob)
        guard !rawKnob.isEmpty else { return }
        let isVertical = scroller.bounds.height > scroller.bounds.width
        let active = scroller.isHovered || scroller.isDragging

        if active {
            let slot = scroller.rect(for: .knobSlot)
            if !slot.isEmpty {
                let trackRect = VirtualScroller.expandedTrackRect(
                    slot, bounds: bounds, isVertical: isVertical
                ).insetBy(dx: Self.strokeInset, dy: Self.strokeInset)
                let trackRadius = min(trackRect.width, trackRect.height) / 2
                let trackPath = NSBezierPath(
                    roundedRect: trackRect, xRadius: trackRadius, yRadius: trackRadius)
                scroller.chromeFill(orSystem: .textBackgroundColor)
                    .withAlphaComponent(Self.activeTrackAlpha).setFill()
                trackPath.fill()
                NSColor.separatorColor.withAlphaComponent(Self.activeTrackBorderAlpha).setStroke()
                trackPath.lineWidth = 1
                trackPath.stroke()
            }
        }

        let knobRect =
            active
            ? expandedKnobRect(rawKnob, isVertical: isVertical) : rawKnob
        let knobRadius = min(knobRect.width, knobRect.height) / 2
        let alpha = active ? Self.activeKnobAlpha : Self.idleKnobAlpha
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: knobRect, xRadius: knobRadius, yRadius: knobRadius).fill()
    }

    private func expandedKnobRect(_ rect: NSRect, isVertical: Bool) -> NSRect {
        if isVertical {
            let lead = min(Self.knobHoverExpansion, max(0, rect.minX - Self.knobMargin))
            return NSRect(
                x: rect.minX - lead, y: rect.minY,
                width: rect.width + lead, height: rect.height)
        }
        let top = min(Self.knobHoverExpansion, max(0, rect.minY - Self.knobMargin))
        return NSRect(
            x: rect.minX, y: rect.minY - top,
            width: rect.width, height: rect.height + top)
    }
}
