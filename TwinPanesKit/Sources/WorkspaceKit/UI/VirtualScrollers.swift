import AppKit

/// Coordinates a vertical/horizontal pair of `VirtualScroller`s on a virtualized view:
/// adopts `NSScroller.preferredScrollerStyle`, updates live on system preference changes,
/// manages overlay reveal/hover/drag/auto-hide, and installs hover tracking areas.
@MainActor
public final class VirtualScrollers: NSObject {
    public static let defaultHideDelay: TimeInterval = 0.8
    public static let fadeInDuration: TimeInterval = 0.12
    public static let fadeOutDuration: TimeInterval = 0.25

    /// Optional override for app smoke tests exercising both `.overlay` and `.legacy`
    /// without mutating global `UserDefaults`.
    public static var preferredStyleOverride: NSScroller.Style?

    public typealias TimerScheduler =
        @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> @Sendable () -> Void

    private static let trackingAxisKey = "VirtualScrollerAxis"
    private static let defaultThickness: CGFloat = 15
    private static let defaultLength: CGFloat = 100

    public let vertical = VirtualScroller(
        frame: NSRect(x: 0, y: 0, width: defaultThickness, height: defaultLength))
    public let horizontal = VirtualScroller(
        frame: NSRect(x: 0, y: 0, width: defaultLength, height: defaultThickness))
    public private(set) var style: NSScroller.Style
    public var onStyleChange: (@MainActor () -> Void)?

    private let notificationCenter: NotificationCenter
    nonisolated(unsafe) private var styleObserver: NSObjectProtocol?
    nonisolated(unsafe) private var hideCancels: [VirtualScrollerAxis: @Sendable () -> Void] = [:]

    private let styleProvider: @MainActor () -> NSScroller.Style
    private let hideDelay: TimeInterval
    private let animateTransitions: Bool
    private let scheduleTimer: TimerScheduler
    private var trackedRects: [VirtualScrollerAxis: NSRect] = [:]
    private var trackingAreas: [VirtualScrollerAxis: NSTrackingArea] = [:]

    public init(
        notificationCenter: NotificationCenter = .default,
        styleProvider: (@MainActor () -> NSScroller.Style)? = nil,
        hideDelay: TimeInterval = VirtualScrollers.defaultHideDelay,
        animateTransitions: Bool = true,
        scheduleTimer: TimerScheduler? = nil
    ) {
        let resolvedProvider =
            styleProvider ?? { Self.preferredStyleOverride ?? NSScroller.preferredScrollerStyle }
        self.notificationCenter = notificationCenter
        self.styleProvider = resolvedProvider
        self.hideDelay = hideDelay
        self.animateTransitions = animateTransitions
        self.scheduleTimer = scheduleTimer ?? Self.defaultTimerScheduler
        self.style = resolvedProvider()
        super.init()

        for bar in [vertical, horizontal] {
            bar.knobStyle = .default
            bar.scrollerStyle = style
            bar.alphaValue = style == .legacy ? 1 : 0
        }
        vertical.onDragChanged = { [weak self] dragging in
            self?.setDragging(dragging, for: .vertical)
        }
        horizontal.onDragChanged = { [weak self] dragging in
            self?.setDragging(dragging, for: .horizontal)
        }

        styleObserver = notificationCenter.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.applyStyle(self.styleProvider())
            }
        }
    }

    deinit {
        if let styleObserver { notificationCenter.removeObserver(styleObserver) }
        for cancel in hideCancels.values { cancel() }
    }

    private static let defaultTimerScheduler: TimerScheduler = { delay, fire in
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            fire()
        }
        return { task.cancel() }
    }

    /// Attaches both scrollers as subviews of `host` with their scroll actions.
    public func attach(to host: NSView, verticalAction: Selector, horizontalAction: Selector) {
        vertical.target = host
        vertical.action = verticalAction
        horizontal.target = host
        horizontal.action = horizontalAction
        host.addSubview(vertical)
        host.addSubview(horizontal)
    }

    public var scrollerThickness: CGFloat {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: style)
    }

    public var reservedWidth: CGFloat {
        style == .legacy ? scrollerThickness : 0
    }

    public func reservedHeight(hasHorizontalOverflow: Bool) -> CGFloat {
        style == .legacy && hasHorizontalOverflow ? scrollerThickness : 0
    }

    public func applyStyle(_ newStyle: NSScroller.Style) {
        guard newStyle != style else { return }
        style = newStyle
        cancelAllTimers()
        for bar in [vertical, horizontal] {
            bar.isHovered = false
            bar.isDragging = false
            bar.isOverlayVisible = false
            bar.scrollerStyle = newStyle
            bar.alphaValue = newStyle == .legacy ? 1 : 0
        }
        onStyleChange?()
    }

    public func reveal(_ axis: VirtualScrollerAxis) {
        guard style == .overlay else { return }
        let bar = bar(for: axis)
        guard !bar.isHidden, bar.isEnabled else { return }
        cancelTimer(for: axis)
        if !bar.isOverlayVisible || bar.alphaValue < 1 {
            bar.isOverlayVisible = true
            bar.refreshOverlayPaint()
            setAlpha(1, on: bar, duration: Self.fadeInDuration)
        }
        if !bar.isHovered && !bar.isDragging {
            scheduleIdleHide(for: axis)
        }
    }

    public func hideIdleOverlay(for axis: VirtualScrollerAxis, animated: Bool = true) {
        cancelTimer(for: axis)
        guard style == .overlay else { return }
        let bar = bar(for: axis)
        guard !bar.isHovered && !bar.isDragging else { return }
        bar.isOverlayVisible = false
        setAlpha(0, on: bar, duration: animated ? Self.fadeOutDuration : 0)
    }

    public func hideAllImmediately() {
        cancelAllTimers()
        guard style == .overlay else { return }
        for axis in [VirtualScrollerAxis.vertical, .horizontal] {
            let bar = bar(for: axis)
            guard !bar.isHovered && !bar.isDragging else { continue }
            bar.isOverlayVisible = false
            bar.alphaValue = 0
        }
    }

    public func setHovered(_ hovered: Bool, for axis: VirtualScrollerAxis) {
        let bar = bar(for: axis)
        if hovered {
            guard style == .overlay, !bar.isHidden, bar.isEnabled else { return }
            bar.isHovered = true
            bar.refreshOverlayPaint()
            reveal(axis)
        } else {
            bar.isHovered = false
            bar.refreshOverlayPaint()
            if style == .overlay && bar.isOverlayVisible && !bar.isDragging {
                scheduleIdleHide(for: axis)
            }
        }
    }

    public func syncAvailability() {
        for axis in [VirtualScrollerAxis.vertical, .horizontal] {
            let bar = bar(for: axis)
            guard bar.isHidden || !bar.isEnabled else { continue }
            cancelTimer(for: axis)
            bar.isHovered = false
            bar.isDragging = false
            if style == .overlay {
                bar.isOverlayVisible = false
                bar.alphaValue = 0
            }
        }
    }

    public func clearHoverAndTimers() {
        cancelAllTimers()
        for bar in [vertical, horizontal] {
            bar.isHovered = false
            bar.isDragging = false
            if style == .overlay {
                bar.isOverlayVisible = false
                bar.alphaValue = 0
            }
        }
    }

    public func updateTrackingAreas(in host: NSView) {
        var desired: [VirtualScrollerAxis: NSRect] = [:]
        if style == .overlay {
            for axis in [VirtualScrollerAxis.vertical, .horizontal] {
                let bar = bar(for: axis)
                if !bar.isHidden, bar.isEnabled, !bar.frame.isEmpty {
                    desired[axis] = bar.frame
                }
            }
        }
        guard desired != trackedRects else { return }
        for area in trackingAreas.values {
            host.removeTrackingArea(area)
        }
        trackingAreas.removeAll()
        trackedRects = desired
        for (axis, rect) in desired {
            var options: NSTrackingArea.Options = [
                .mouseEnteredAndExited, .activeInActiveApp,
            ]
            let isInside =
                host.window.map {
                    NSMouseInRect(
                        host.convert($0.mouseLocationOutsideOfEventStream, from: nil), rect,
                        host.isFlipped)
                } ?? false
            if isInside && bar(for: axis).isHovered { options.insert(.assumeInside) }
            let area = NSTrackingArea(
                rect: rect, options: options, owner: host,
                userInfo: [Self.trackingAxisKey: axis])
            host.addTrackingArea(area)
            trackingAreas[axis] = area
            if !isInside && bar(for: axis).isHovered {
                setHovered(false, for: axis)
            }
        }
        for axis in [VirtualScrollerAxis.vertical, .horizontal] where desired[axis] == nil {
            if bar(for: axis).isHovered { setHovered(false, for: axis) }
        }
    }

    @discardableResult
    public func handleMouseEntered(with event: NSEvent) -> Bool {
        guard let axis = event.trackingArea?.userInfo?[Self.trackingAxisKey] as? VirtualScrollerAxis
        else { return false }
        setHovered(true, for: axis)
        return true
    }

    @discardableResult
    public func handleMouseExited(with event: NSEvent) -> Bool {
        guard let axis = event.trackingArea?.userInfo?[Self.trackingAxisKey] as? VirtualScrollerAxis
        else { return false }
        setHovered(false, for: axis)
        return true
    }

    private func bar(for axis: VirtualScrollerAxis) -> VirtualScroller {
        axis == .vertical ? vertical : horizontal
    }

    public func setDragging(_ dragging: Bool, for axis: VirtualScrollerAxis) {
        let bar = bar(for: axis)
        bar.isDragging = dragging
        // `NSScroller.mouseDown` runs a modal tracking loop that can swallow `mouseExited`
        // if the user drags off the track and releases, so reconcile hover on mouse-up.
        if !dragging, let host = bar.superview, let window = host.window {
            let point = host.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            bar.isHovered = NSMouseInRect(point, bar.frame, host.isFlipped)
        }
        bar.refreshOverlayPaint()
        guard style == .overlay else { return }
        if dragging {
            reveal(axis)
        } else if bar.isOverlayVisible && !bar.isHovered {
            scheduleIdleHide(for: axis)
        }
    }

    private func scheduleIdleHide(for axis: VirtualScrollerAxis) {
        cancelTimer(for: axis)
        hideCancels[axis] = scheduleTimer(hideDelay) { [weak self] in
            self?.hideIdleOverlay(for: axis, animated: true)
        }
    }

    private func cancelTimer(for axis: VirtualScrollerAxis) {
        hideCancels.removeValue(forKey: axis)?()
    }

    private func cancelAllTimers() {
        for axis in [VirtualScrollerAxis.vertical, .horizontal] {
            cancelTimer(for: axis)
        }
    }

    private func setAlpha(_ target: CGFloat, on bar: VirtualScroller, duration: TimeInterval) {
        guard animateTransitions, duration > 0, bar.window != nil else {
            bar.alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            bar.animator().alphaValue = target
        }
    }
}
