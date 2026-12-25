import AppKit

/// A progress bar in a restyling theme's colors. NSProgressIndicator takes no color, so
/// this view draws the bar itself then, and shows AppKit's own under the other themes.
public final class ThemedProgressBar: NSView {
    private static let trackHeight: CGFloat = 6

    /// AppKit's bar, which also sizes this view under every theme, so that switching
    /// themes moves nothing.
    public let indicator = NSProgressIndicator()

    /// `nil` under a theme that leaves the bars as they are.
    public var style: BarStyle? {
        didSet {
            guard style != oldValue else { return }
            chooseBar()
        }
    }

    /// How much is done, `0...1`; `nil` while that isn't known.
    public private(set) var fraction: Double? = 0

    public init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        indicator.style = .bar
        indicator.controlSize = .small
        indicator.isIndeterminate = false
        indicator.minValue = 0
        indicator.maxValue = 1
        indicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor),
            indicator.trailingAnchor.constraint(equalTo: trailingAnchor),
            indicator.topAnchor.constraint(equalTo: topAnchor),
            indicator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public func show(fraction: Double?) {
        self.fraction = fraction.map { min(max($0, 0), 1) }
        indicator.isIndeterminate = self.fraction == nil
        if let done = self.fraction {
            indicator.doubleValue = done
        } else {
            indicator.startAnimation(nil)
        }
        chooseBar()
    }

    /// Progress of unknown extent stays AppKit's, which animates it.
    private func chooseBar() {
        indicator.isHidden = style != nil && fraction != nil
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let style, let fraction else { return }
        let track = NSRect(
            x: 0, y: (bounds.height - Self.trackHeight) / 2, width: bounds.width,
            height: Self.trackHeight)
        let radius = Self.trackHeight / 2
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).addClip()
        style.hairline.setFill()
        track.fill()
        style.accent.setFill()
        NSRect(x: 0, y: track.minY, width: track.width * fraction, height: track.height).fill()
    }
}
