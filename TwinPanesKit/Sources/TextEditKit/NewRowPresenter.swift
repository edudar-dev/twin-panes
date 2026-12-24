import AppKit
import TwinPanesCore

/// A text view whose new rows are marked, in the offsets it counts its text in.
@MainActor
protocol NewRowSurface: AnyObject {
    /// The view the marks are laid over.
    var markHost: NSView { get }
    /// What is in view; nil while nothing is shown.
    var visibleOffsets: Range<UInt64>? { get }
    /// Where the part of `rows` in view is, in `markHost`; nil when none of it is.
    /// `visible` is `visibleOffsets`, read once for all the marks of a frame.
    func markFrame(of rows: Range<UInt64>, in visible: Range<UInt64>) -> NSRect?
    /// Adds the marks' overlay, under any control floating over the text.
    func addMarks(_ overlay: NSView)
}

extension NewRowSurface {
    func addMarks(_ overlay: NSView) { markHost.addSubview(overlay) }
}

/// Draws a surface's new-row marks over it and times their fade, without redrawing the text
/// (docs/spec/editors.md#following-a-file).
@MainActor
final class NewRowPresenter: NSObject {
    private static let frameInterval = 1.0 / 20

    weak var surface: (any NewRowSurface)?
    /// Seconds on a clock that only goes forward; tests replace it.
    var now: () -> Double = { CACurrentMediaTime() }
    /// Whether the window is active and key; tests replace it.
    var isAttended: (NSView) -> Bool = {
        NSApp.isActive && $0.window?.isKeyWindow == true
    }
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    let overlay = NewRowMarksView()
    var isTiming: Bool { timer != nil }
    private var marks = NewRowMarks()
    private var timer: Timer?

    override init() {
        super.init()
        for name in [
            NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification,
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(attentionChanged), name: name, object: nil)
        }
    }

    /// Marks `rows`, which were just appended.
    func append(_ rows: Range<UInt64>) {
        guard let host = surface?.markHost else { return }
        marks.append(rows, at: now(), isAttended: isAttended(host))
        refresh()
    }

    /// The text was replaced, not appended to.
    func reset() {
        marks.reset()
        refresh()
    }

    /// `count` offsets went from the start of the text.
    func dropFirst(_ count: UInt64) {
        marks.dropFirst(count)
        refresh()
    }

    /// Lays the marks out again, for a view that moved or a window that changed.
    func refresh() {
        guard let surface else { return keepTime(false) }
        let host = surface.markHost
        let time = now()
        let visible = marks.isEmpty ? nil : surface.visibleOffsets
        if isAttended(host), let visible { marks.see(visible, at: time) }
        marks.prune(at: time)
        // A fade once started finishes, also in a window since left.
        keepTime(marks.isFading(at: time))
        guard !marks.isEmpty else {
            overlay.show(tints: [], separators: [])
            return overlay.removeFromSuperview()
        }
        if overlay.superview !== host { surface.addMarks(overlay) }
        overlay.frame = host.bounds
        let reducing = reducesMotion()
        let frame = { (rows: Range<UInt64>) in
            visible.flatMap { surface.markFrame(of: rows, in: $0) }
        }
        overlay.show(
            tints: marks.tints(at: time, reducingMotion: reducing).compactMap { mark in
                frame(mark.rows).map { ($0, mark.strength) }
            },
            // A line goes above a batch's first row, so only where that row is in view.
            separators: marks.separators(at: time, reducingMotion: reducing).compactMap { mark in
                guard visible?.contains(mark.rows.lowerBound) == true else { return nil }
                return frame(mark.rows).map { ($0, mark.strength) }
            })
    }

    @objc private func attentionChanged(_ notification: Notification) {
        if !marks.isEmpty { refresh() }
    }

    private func keepTime(_ isNeeded: Bool) {
        guard isNeeded else {
            timer?.invalidate()
            return timer = nil
        }
        guard timer == nil else { return }
        // The timer keeps the presenter only while a mark fades, a few seconds at most.
        let timer = Timer(
            timeInterval: Self.frameInterval, target: self, selector: #selector(tick),
            userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick() { refresh() }
}

/// The tints and separator lines, as layers over a text view. It takes no clicks.
final class NewRowMarksView: NSView {
    private static let tintAlpha = 0.14
    private static let separatorAlpha = 0.8
    private static let separatorThickness: CGFloat = 1

    private(set) var tintLayers: [CALayer] = []
    private(set) var separatorLayers: [CALayer] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityIdentifier("newRowMarks")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Frames are given in the host's coordinates.
    override var isFlipped: Bool { superview?.isFlipped ?? false }

    /// `tints` frame the new rows; `separators` frame the row each line goes above.
    func show(tints: [(NSRect, Double)], separators: [(NSRect, Double)]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        (tintLayers + separatorLayers).forEach { $0.removeFromSuperlayer() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tintLayers = tints.map { frame, strength in
                add(frame, alpha: Self.tintAlpha, strength: strength)
            }
            separatorLayers = separators.map { row, strength in
                let y = isFlipped ? row.minY : row.maxY - Self.separatorThickness
                let line = NSRect(
                    x: row.minX, y: y, width: row.width, height: Self.separatorThickness)
                return add(line, alpha: Self.separatorAlpha, strength: strength)
            }
        }
    }

    private func add(_ frame: NSRect, alpha: CGFloat, strength: Double) -> CALayer {
        let added = CALayer()
        added.frame = frame
        added.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor
        added.opacity = Float(strength)
        layer?.addSublayer(added)
        return added
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
