import AppKit
import TwinPanesCore

/// Where the large-text viewer is in a text, in file bytes: what a switch to or from Hex and
/// a saved tab carry (`docs/plans/M9b.md`, D-b, D-h).
public struct LargeTextPlace: Equatable, Sendable {
    public var selectedBytes: Range<UInt64>
    /// Where the top row starts.
    public var topByte: UInt64

    public init(selectedBytes: Range<UInt64>, topByte: UInt64) {
        self.selectedBytes = selectedBytes
        self.topByte = topByte
    }
}

/// The read-only viewer Text mode shows for a text too large to edit (D-b, D-g): a banner
/// saying why, over the virtualized surface of what a `LargeTextReader` reads. Releasing it
/// ends the reading.
@MainActor
public final class LargeTextViewController: NSViewController {
    public var readOnlyReason: LargeTextReadOnlyReason {
        get { banner.reason }
        set { banner.reason = newValue }
    }
    /// Whether the file can be written, which names the banner's button.
    public var canSave: Bool {
        get { banner.canSave }
        set { banner.canSave = newValue }
    }
    /// The banner's button.
    public var onSwitchToHex: (@MainActor () -> Void)? {
        get { banner.onSwitchToHex }
        set { banner.onSwitchToHex = newValue }
    }
    /// What takes the keyboard.
    public var textSurface: NSView { textView }

    /// Setting it before the text has been read says where that opens.
    public var place: LargeTextPlace {
        get {
            let current = currentPlace
            return LargeTextPlace(selectedBytes: current.selection.range, topByte: current.topByte)
        }
        set {
            let selection = VirtualTextSelection(
                anchor: newValue.selectedBytes.lowerBound,
                head: newValue.selectedBytes.upperBound)
            kept = Place(selection: selection, topByte: newValue.topByte)
            guard textView.content != nil else { return }
            textView.selection = selection.clamped(to: textView.textBounds)
            scroll(toByte: newValue.topByte)
        }
    }

    /// As `LargeTextPlace`, but knowing which end of the selection moves.
    private struct Place {
        let selection: VirtualTextSelection
        let topByte: UInt64
    }

    let banner = LargeTextBanner()
    let textView: VirtualTextView
    private let reader: LargeTextReader
    /// Where the next content opens; while one is shown, the view holds the place.
    private var kept = Place(selection: .caret(at: 0), topByte: 0)

    public convenience init() {
        self.init(reader: LargeTextReader())
    }

    /// The arguments stand in for the reader and the shaping queue in tests.
    init(reader: LargeTextReader, shapingQueue: DispatchQueue? = nil) {
        self.reader = reader
        textView = VirtualTextView(shapingQueue: shapingQueue)
        super.init(nibName: nil, bundle: nil)
        reader.onContentChange = { [weak self] in self?.showContent() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func loadView() {
        let container = NSView()
        for subview in [banner, textView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: container.topAnchor),
            textView.topAnchor.constraint(equalTo: banner.bottomAnchor),
            textView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
    }

    /// Shows `version` read as `encoding`, or as its start suggests when nil, at the current
    /// place. The surface is blank until that text is made: the last one is no longer the
    /// file's.
    public func read(_ version: LargeTextVersion, as encoding: TextEncoding?) {
        kept = currentPlace
        textView.content = nil
        reader.read(version, as: encoding)
    }

    /// Ends the reading and indexing, for when the viewer is left. `read` takes it up again.
    public func stop() {
        reader.stop()
    }

    private var currentPlace: Place {
        guard let viewport = textView.viewport else { return kept }
        let shownTop = viewport.visibleRows.first.flatMap(\.self)?.bytes?.lowerBound
        return Place(
            selection: textView.selection,
            topByte: shownTop ?? viewport.scroll.anchoredStart ?? kept.topByte)
    }

    private func showContent() {
        textView.content = reader.content
        guard reader.content != nil else { return }
        textView.selection = kept.selection.clamped(to: textView.textBounds)
        // A new content is at the start already, on exact rows if it is indexed.
        if kept.topByte > textView.textBounds.lowerBound { scroll(toByte: kept.topByte) }
    }

    private func scroll(toByte byte: UInt64) {
        textView.viewport?.move { $0.jump(toByte: byte) }
    }
}
