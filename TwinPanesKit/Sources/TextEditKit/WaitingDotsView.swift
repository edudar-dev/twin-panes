import AppKit

/// Three dots pulsing in turn under a followed text's last line, to say that the view is
/// waiting for more (docs/spec/editors.md#following-a-file). Not part of the text.
final class WaitingDotsView: NSView {
    /// The height a surface keeps free under its text for the dots.
    static let stripHeight: CGFloat = 16

    private static let dotCount = 3
    private static let dotDiameter: CGFloat = 4
    private static let dotSpacing: CGFloat = 5
    private static let leading: CGFloat = 8
    private static let restingOpacity: Float = 0.6
    private static let dimOpacity: Float = 0.15
    private static let pulseDuration: CFTimeInterval = 0.6
    private static let stagger: CFTimeInterval = 0.2
    private static let pulseKey = "pulse"

    var color = NSColor.secondaryLabelColor { didSet { needsDisplay = true } }
    /// Whether motion is to be reduced; tests replace it.
    var reducesMotion: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// Whether the view can be seen on screen; tests replace it.
    var isOnScreen: (NSView) -> Bool = {
        $0.window?.occlusionState.contains(.visible) == true
    }

    private(set) var isAnimating = false
    private let dots = (0..<dotCount).map { _ in CALayer() }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        setAccessibilityIdentifier("waitingDots")
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(
                x: Self.leading + CGFloat(index) * (Self.dotDiameter + Self.dotSpacing),
                y: (Self.stripHeight - Self.dotDiameter) / 2, width: Self.dotDiameter,
                height: Self.dotDiameter)
            dot.cornerRadius = Self.dotDiameter / 2
            dot.opacity = Self.restingOpacity
            layer?.addSublayer(dot)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(syncAnimation),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows the dots with their top at `top` in `surface`, which is flipped or not,
    /// the first dot `x` points from its left edge, where the text starts.
    func show(under top: CGFloat, from x: CGFloat = 8, in surface: NSView) {
        if superview !== surface { surface.addSubview(self) }
        let width =
            2 * Self.leading + CGFloat(Self.dotCount) * (Self.dotDiameter + Self.dotSpacing)
        let y = surface.isFlipped ? top : surface.bounds.height - top - Self.stripHeight
        frame = NSRect(x: x - Self.leading, y: y, width: width, height: Self.stripHeight)
        isHidden = false
        syncAnimation()
    }

    func hide() {
        guard !isHidden else { return }
        isHidden = true
        syncAnimation()
    }

    /// Starts or stops the pulse to match what is shown and the system's settings.
    @objc func syncAnimation() {
        let animates = !isHiddenOrHasHiddenAncestor && isOnScreen(self) && !reducesMotion()
        guard animates != isAnimating else { return }
        isAnimating = animates
        for (index, dot) in dots.enumerated() {
            guard animates else {
                dot.removeAnimation(forKey: Self.pulseKey)
                continue
            }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = Self.dimOpacity
            pulse.toValue = Self.restingOpacity
            pulse.duration = Self.pulseDuration
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.beginTime = CACurrentMediaTime() + Double(index) * Self.stagger
            dot.add(pulse, forKey: Self.pulseKey)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(syncAnimation),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        syncAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncAnimation()
    }

    override var wantsUpdateLayer: Bool { true }

    /// Runs under the view's appearance, so that the color resolves in it.
    override func updateLayer() {
        for dot in dots { dot.backgroundColor = color.cgColor }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
