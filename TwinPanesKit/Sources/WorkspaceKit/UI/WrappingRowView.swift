import AppKit

/// Where the controls of a `WrappingRowView` go: one line while they fit, more when the
/// width runs out.
public struct WrappingRowLayout: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var size: CGSize
        /// Takes the room its line has left over.
        public var fills: Bool
        /// Pushed to the line's trailing end, with any items after it. Has no effect on a
        /// line that took another item's position through `alignsWith`.
        public var isTrailing: Bool
        /// Begins a new line even if the one before has room.
        public var startsRow: Bool
        /// The index of an earlier item whose position and width this one takes, if the
        /// rest of its row then still fits on the line.
        public var alignsWith: Int?

        public init(
            size: CGSize, fills: Bool = false, isTrailing: Bool = false, startsRow: Bool = false,
            alignsWith: Int? = nil
        ) {
            self.size = size
            self.fills = fills
            self.isTrailing = isTrailing
            self.startsRow = startsRow
            self.alignsWith = alignsWith
        }
    }

    public struct Metrics: Equatable, Sendable {
        public var horizontalInset: CGFloat
        public var verticalInset: CGFloat
        public var spacing: CGFloat
        public var lineSpacing: CGFloat
        public var minimumLineHeight: CGFloat

        public init(
            horizontalInset: CGFloat, verticalInset: CGFloat, spacing: CGFloat,
            lineSpacing: CGFloat, minimumLineHeight: CGFloat = 0
        ) {
            self.horizontalInset = horizontalInset
            self.verticalInset = verticalInset
            self.spacing = spacing
            self.lineSpacing = lineSpacing
            self.minimumLineHeight = minimumLineHeight
        }
    }

    /// One frame per item, measured from the top left.
    public var frames: [CGRect]
    public var height: CGFloat

    public static func arrange(_ items: [Item], width: CGFloat, metrics: Metrics) -> Self {
        var arrangement = Arrangement(items: items, width: width, metrics: metrics)
        for index in items.indices { arrangement.add(index) }
        return arrangement.finished()
    }

    private struct Arrangement {
        let items: [Item]
        let metrics: Metrics
        /// The room between the insets.
        let room: CGFloat
        var frames: [CGRect]
        /// The items of the line being filled, and how far from the leading inset it starts.
        var line: [(index: Int, width: CGFloat)] = []
        var lead: CGFloat = 0
        /// A line that took another's position keeps the widths it was given.
        var isAligned = false
        var top: CGFloat
        var lines = 0

        init(items: [Item], width: CGFloat, metrics: Metrics) {
            self.items = items
            self.metrics = metrics
            room = max(0, width - 2 * metrics.horizontalInset)
            frames = Array(repeating: .zero, count: items.count)
            top = metrics.verticalInset
        }

        private var used: CGFloat {
            lead + line.reduce(0) { $0 + $1.width }
                + metrics.spacing * CGFloat(max(0, line.count - 1))
        }

        mutating func add(_ index: Int) {
            let item = items[index]
            var width = min(item.size.width, room)
            if item.startsRow {
                close()
                if let target = item.alignsWith, fits(rowAt: index, alignedWith: target) {
                    lead = frames[target].minX - metrics.horizontalInset
                    width = frames[target].width
                    isAligned = true
                }
            } else if !line.isEmpty, used + metrics.spacing + width > room {
                close()
            }
            line.append((index, width))
        }

        /// Whether the row beginning at `index` stays on one line when it takes the
        /// position and width of `target`.
        private func fits(rowAt index: Int, alignedWith target: Int) -> Bool {
            let rest = items[(index + 1)...].prefix { !$0.startsRow }
            let end = rest.reduce(frames[target].maxX) { $0 + metrics.spacing + $1.size.width }
            return end <= metrics.horizontalInset + room
        }

        private mutating func close() {
            guard !line.isEmpty else { return }
            let spare = isAligned ? 0 : max(0, room - used)
            let filling = line.firstIndex { items[$0.index].fills }
            let trailing = line.firstIndex { items[$0.index].isTrailing }
            let height = line.reduce(metrics.minimumLineHeight) {
                max($0, items[$1.index].size.height)
            }
            if lines > 0 { top += metrics.lineSpacing }
            var x = metrics.horizontalInset + lead
            for (position, entry) in line.enumerated() {
                var width = entry.width
                if position == filling { width += spare }
                if filling == nil, position == trailing { x += spare }
                let size = items[entry.index].size
                frames[entry.index] = CGRect(
                    x: x, y: top + ((height - size.height) / 2).rounded(.down), width: width,
                    height: size.height)
                x += width + metrics.spacing
            }
            top += height
            lines += 1
            line = []
            lead = 0
            isAligned = false
        }

        mutating func finished() -> WrappingRowLayout {
            close()
            return WrappingRowLayout(frames: frames, height: top + metrics.verticalInset)
        }
    }
}

/// A row of controls that wraps onto more lines when it is too narrow for them, so it never
/// holds the view around it wide. Its height follows the lines it needs.
public final class WrappingRowView: NSView {
    public struct Control {
        public let view: NSView
        /// Nil takes the view's intrinsic width.
        public var width: CGFloat?
        public var fills: Bool
        public var isTrailing: Bool
        public var startsRow: Bool
        /// The most of its width that counts when lines are broken, so long text truncates
        /// rather than push the controls after it to another line. Meant for a control that
        /// fills.
        public var shrinksTo: CGFloat?
        /// An earlier control to line up under; see `WrappingRowLayout.Item.alignsWith`.
        public var alignsWith: NSView?

        public init(
            _ view: NSView, width: CGFloat? = nil, fills: Bool = false, isTrailing: Bool = false,
            startsRow: Bool = false, alignsWith: NSView? = nil, shrinksTo: CGFloat? = nil
        ) {
            self.view = view
            self.width = width
            self.fills = fills
            self.isTrailing = isTrailing
            self.startsRow = startsRow
            self.alignsWith = alignsWith
            self.shrinksTo = shrinksTo
        }
    }

    private let controls: [Control]
    public var metrics: WrappingRowLayout.Metrics {
        didSet {
            guard metrics != oldValue else { return }
            height?.constant = oneLineHeight
            reflow()
        }
    }
    private var height: NSLayoutConstraint?

    public init(_ controls: [Control], metrics: WrappingRowLayout.Metrics) {
        self.controls = controls
        self.metrics = metrics
        super.init(frame: .zero)
        for control in controls { addSubview(control.view) }
        let height = heightAnchor.constraint(equalToConstant: oneLineHeight)
        height.isActive = true
        self.height = height
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The height until a width is known to break lines by.
    private var oneLineHeight: CGFloat {
        let lineHeight = controls.reduce(metrics.minimumLineHeight) {
            max($0, Self.size(of: $1).height)
        }
        return lineHeight + 2 * metrics.verticalInset
    }

    override public var isFlipped: Bool { true }

    /// Lays the controls out again. Call it after showing, hiding or retitling one.
    public func reflow() {
        needsLayout = true
    }

    override public func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let shown = controls.filter { !$0.view.isHidden }
        let items = shown.map { control in
            WrappingRowLayout.Item(
                size: Self.size(of: control), fills: control.fills,
                isTrailing: control.isTrailing, startsRow: control.startsRow,
                alignsWith: control.alignsWith.flatMap { target in
                    shown.firstIndex { $0.view === target }
                })
        }
        let arranged = WrappingRowLayout.arrange(items, width: bounds.width, metrics: metrics)
        for (control, frame) in zip(shown, arranged.frames) {
            control.view.frame = control.view.frame(forAlignmentRect: frame)
        }
        if height?.constant != arranged.height { height?.constant = arranged.height }
    }

    private static func size(of control: Control) -> CGSize {
        let intrinsic = control.view.intrinsicContentSize
        let fitting = control.view.fittingSize
        let width =
            control.width
            ?? (intrinsic.width == NSView.noIntrinsicMetric ? fitting.width : intrinsic.width)
        return CGSize(
            width: min(width, control.shrinksTo ?? width),
            height: intrinsic.height == NSView.noIntrinsicMetric ? fitting.height : intrinsic.height
        )
    }
}
