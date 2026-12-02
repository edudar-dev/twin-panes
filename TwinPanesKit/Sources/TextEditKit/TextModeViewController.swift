import AppKit
import TwinPanesCore

/// A file's text as the view shows it: the encoding it was decoded with and the map
/// between the view's UTF-16 offsets and the file's bytes after the byte order mark (D-d).
public struct LoadedText: Sendable {
    public let detection: EncodingDetection
    public internal(set) var byteMap: TextByteMap
    /// Where the lines start in the view's UTF-16 offsets (D-g).
    public internal(set) var lineStarts: LineStarts
    /// The longest line's bytes as UTF-8 in the decoded text (`TextModeLimits.lineByteCount`).
    public let longestLineByteCount: Int
    /// The line endings the file has, counted while decoding (D-j).
    public let lineEndings: LineEndingCounts
}

/// What typing in the text view does to the file: `range` of the bytes becomes `bytes`,
/// and the selection goes from `selectionBefore` to `selectionAfter`, all in file bytes.
public struct TextByteEdit: Equatable, Sendable {
    public let range: Range<UInt64>
    public let bytes: Data
    public let selectionBefore: Range<UInt64>
    public let selectionAfter: Range<UInt64>

    public init(
        range: Range<UInt64>, bytes: Data, selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>
    ) {
        self.range = range
        self.bytes = bytes
        self.selectionBefore = selectionBefore
        self.selectionAfter = selectionAfter
    }
}

/// Where the latest `TextModeViewController.load` stands.
public enum TextLoadState: Sendable {
    case notLoaded
    case loading
    case loaded(LoadedText)
    /// Reading the file failed; the view is empty.
    case failed(any Error)
}

/// The text mode's view (`docs/plans/M9a.md`, D-g): a read-only TextKit 2 text view over a
/// file's decoded text, placeholders (D-c) on a tinted background, lines wrapped to the view unless
/// `setWrapsLines(false)`.
@MainActor
public final class TextModeViewController: NSViewController, NSTextViewDelegate {
    /// The hex view's default font size, so switching modes keeps the text's size.
    static let fontSize: CGFloat = 13
    /// Semantic, so it follows Light and Dark Mode; set as a storage attribute, so it is
    /// resolved when drawn.
    static let placeholderBackground = NSColor.systemOrange.withAlphaComponent(0.3)
    /// Leaves room at the line ends. Unwrapped, TextKit 2 sizes the view without the line
    /// fragment padding (spike finding), so the inset replaces the padding.
    private static let textInset = NSSize(width: 5, height: 0)
    /// A text container's size in the direction it doesn't limit.
    private static let unlimited = CGFloat.greatestFiniteMagnitude

    /// What `load` produces off the main actor: the text with its placeholders, and the
    /// encoding and map that go with it.
    private struct DecodedFile: Sendable {
        let loaded: LoadedText
        let text: DecodedText
    }

    public let textView = NSTextView(usingTextLayoutManager: true)
    public private(set) var loadState = TextLoadState.notLoaded
    /// How many loads have started.
    public private(set) var latestLoad = 0
    /// The map's half of the typing edit in flight: the text is known only once the storage
    /// has changed (`textDidChange`).
    private var pendingMapEdit: PendingMapEdit?
    private struct PendingMapEdit {
        let units: Range<Int>
        let replacement: TextReplacement
        let translator: TextEditTranslator
    }
    /// Whether lines wrap to the view's width (D-g); unwrapped, the view scrolls
    /// horizontally.
    public private(set) var wrapsLines = true
    /// Called on the main actor whenever the selection or the cursor moves, or typing
    /// changes the text.
    public var onSelectionChange: (@MainActor () -> Void)?
    /// Whether the owner lets the text be edited (the session isn't read-only). The view is
    /// editable only while this holds and a load has finished.
    public var canEdit = false {
        didSet { updateEditability() }
    }
    /// Offers the owner a typing edit before the storage changes. Returns whether the
    /// session took it; if not, the storage stays as it was.
    public var onEdit: (@MainActor (TextByteEdit) -> Bool)?
    /// Called when typing was refused because the file's encoding can't hold a character.
    public var onRefusedInput: (@MainActor (UnencodableCharacter) -> Void)?

    public init() {
        super.init(nibName: nil, bundle: nil)
        configureTextView()
        textView.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func loadView() {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        scrollView.verticalRulerView = LineNumberRuler(textView: textView, scrollView: scrollView)
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        view = scrollView
        applyWrapping()
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(viewportMoved), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView)
    }

    var lineNumberRuler: LineNumberRuler? {
        (view as? NSScrollView)?.verticalRulerView as? LineNumberRuler
    }

    private static var textAttributes: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.textColor,
        ]
    }

    private func configureTextView() {
        textView.isEditable = false
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.usesFindBar = false
        textView.usesFindPanel = false
        textView.typingAttributes = Self.textAttributes
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = Self.textInset
    }

    /// Reads `source` off the main actor, decodes it in the encoding `EncodingDetector`
    /// picks (D-b) and shows the text. Returns once the view shows it, the load failed
    /// (`loadState` says why), or a later call superseded it; a superseded load changes
    /// nothing.
    public func load(_ source: any ByteReading) async {
        latestLoad += 1
        let thisLoad = latestLoad
        loadState = .loading
        updateEditability()
        let result = await Self.decodeOffMain(source)
        guard thisLoad == latestLoad else { return }
        switch result {
        case .success(let file): show(file)
        case .failure(let error): showFailure(error)
        }
    }

    /// Runs on a dispatch queue, not Swift concurrency's few threads: reading blocks on
    /// disk I/O.
    private nonisolated static func decodeOffMain(
        _ source: any ByteReading
    ) async -> Result<DecodedFile, any Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Result { try decode(source) })
            }
        }
    }

    private nonisolated static func decode(_ source: any ByteReading) throws -> DecodedFile {
        let detection = try EncodingDetector.detect(source)
        let start = min(UInt64(detection.byteOrderMarkLength), source.length)
        let bytes = try source.readSequential(start..<source.length)
        let text = TextDecoder.decode(bytes, as: detection.encoding)
        let byteMap = TextByteMap(text, encoding: detection.encoding)
        var lineEndingCounter = LineEndingCounter(encoding: detection.encoding)
        lineEndingCounter.add(bytes)
        return DecodedFile(
            loaded: LoadedText(
                detection: detection, byteMap: byteMap, lineStarts: LineStarts(text.text),
                longestLineByteCount: longestLineByteCount(of: text.text),
                lineEndings: lineEndingCounter.counts), text: text)
    }

    /// Lines end at LF, CR or CR LF; the CR LF pair adds an empty line, which is shorter.
    private nonisolated static func longestLineByteCount(of text: String) -> Int {
        var text = text
        return text.withUTF8 { bytes in
            var longest = 0
            var current = 0
            for byte in bytes {
                if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                    longest = max(longest, current)
                    current = 0
                } else {
                    current += 1
                }
            }
            return max(longest, current)
        }
    }

    /// Wraps lines to the view, or lays each out on one line with horizontal scrolling,
    /// the view as wide as the longest line laid out so far. The selection stays and is
    /// scrolled into view.
    public func setWrapsLines(_ wraps: Bool) {
        wrapsLines = wraps
        guard isViewLoaded else { return }
        applyWrapping()
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    private var scrollView: NSScrollView? { viewIfLoaded as? NSScrollView }

    private func applyWrapping() {
        guard let scrollView, let container = textView.textContainer else { return }
        scrollView.hasHorizontalScroller = !wrapsLines
        textView.isHorizontallyResizable = !wrapsLines
        textView.autoresizingMask = wrapsLines ? [.width] : []
        container.widthTracksTextView = wrapsLines
        if wrapsLines {
            let clipWidth = scrollView.contentView.bounds.width
            textView.setFrameSize(NSSize(width: clipWidth, height: textView.frame.height))
            container.size = NSSize(width: clipWidth, height: Self.unlimited)
        } else {
            container.size = NSSize(width: Self.unlimited, height: Self.unlimited)
            fitWidthToLaidOutLines()
        }
    }

    /// Unwrapped, TextKit 2 leaves the view at the clip view's width and doesn't count the
    /// inset (spike finding, D-a), so the view is sized to the longest line laid out so
    /// far. Only the viewport is laid out here: a longer line further away widens the view
    /// once it has scrolled into view.
    private func fitWidthToLaidOutLines() {
        guard !wrapsLines, let scrollView, let layout = textView.textLayoutManager else { return }
        layout.textViewportLayoutController.layoutViewport()
        let usedWidth = ceil(layout.usageBoundsForTextContainer.width)
        let width = max(
            scrollView.contentView.bounds.width, usedWidth + 2 * Self.textInset.width)
        guard width != textView.frame.width else { return }
        textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
    }

    @objc private func viewportMoved(_ notification: Notification) {
        fitWidthToLaidOutLines()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        // Typing moves the cursor before `textDidChange` brings the indexes up to date.
        guard pendingMapEdit == nil else { return }
        onSelectionChange?()
    }

    // MARK: Typing (D-e)

    private func updateEditability() {
        if case .loaded = loadState {
            textView.isEditable = canEdit
        } else {
            textView.isEditable = false
        }
    }

    /// Offers one replacement to the owner as a byte edit; refuses what the encoding can't
    /// hold, what the owner refuses and, until multi-selection edits exist, several ranges.
    public func textView(
        _ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue],
        replacementStrings: [String]?
    ) -> Bool {
        guard let replacementStrings else { return true }  // attributes only
        guard canEdit, case .loaded(let loaded) = loadState, affectedRanges.count == 1,
            let replacementString = replacementStrings.first,
            let range = Range(affectedRanges[0].rangeValue)
        else {
            NSSound.beep()
            return false
        }
        // The cursor's neighbours may be placeholders, whose tint typed text mustn't take.
        textView.typingAttributes = Self.textAttributes
        let translator = TextEditTranslator(
            encoding: loaded.detection.encoding,
            byteOrderMarkLength: loaded.detection.byteOrderMarkLength)
        let replacement = TextReplacement(range, with: replacementString)
        guard let edit = TextEdit([replacement]) else { return false }
        let characters = textView.string as NSString
        let byteEdit: RangeReplacement
        switch translator.translate(edit, in: characters, map: loaded.byteMap) {
        case .success(let byteEdits): byteEdit = byteEdits[0]
        case .failure(let unencodable):
            NSSound.beep()
            onRefusedInput?(unencodable)
            return false
        }
        let units = translator.characterRange(range, in: characters)
        let cursorAfter = byteEdit.range.lowerBound + UInt64(byteEdit.bytes.count)
        let accepted =
            onEdit?(
                TextByteEdit(
                    range: byteEdit.range, bytes: byteEdit.bytes,
                    selectionBefore: fileBytes(of: textView.selectedRange(), in: loaded),
                    selectionAfter: cursorAfter..<cursorAfter)) ?? false
        guard accepted else { return false }
        updateLineStarts(replacing: units, with: replacement, translator: translator)
        pendingMapEdit = PendingMapEdit(
            units: units, replacement: replacement, translator: translator)
        return true
    }

    public func textDidChange(_ notification: Notification) {
        guard let pending = pendingMapEdit else { return }
        pendingMapEdit = nil
        let characters = textView.string as NSString
        editLoadedText { loaded in
            pending.translator.updateMap(
                &loaded.byteMap, replacing: pending.units, with: pending.replacement, in: characters
            )
        }
        fitWidthToLaidOutLines()
        onSelectionChange?()
    }

    // MARK: Return (D-g, D-j)

    private static let lineBreakCommands = [
        #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
    ]

    /// Return inserts the file's line ending, as typed text, instead of AppKit's LF. The
    /// ending is the dominant one counted when the file loaded (D-j); edits don't update
    /// the counts, step 18 does.
    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard Self.lineBreakCommands.contains(commandSelector), canEdit,
            case .loaded(let loaded) = loadState
        else { return false }
        textView.insertText(
            Self.characters(of: loaded.lineEndings.dominant),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        return true
    }

    private static func characters(of ending: LineEnding) -> String {
        switch ending {
        case .lf: "\n"
        case .crlf: "\r\n"
        case .cr: "\r"
        }
    }

    private func fileBytes(of selection: NSRange, in loaded: LoadedText) -> Range<UInt64> {
        let characters = textView.string as NSString
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        func fileByte(_ unit: Int) -> UInt64 {
            skip + UInt64(loaded.byteMap.byteOffset(forUnit: unit, in: characters))
        }
        return fileByte(selection.location)..<fileByte(NSMaxRange(selection))
    }

    /// Runs while the storage still holds the text before the edit.
    private func updateLineStarts(
        replacing units: Range<Int>, with replacement: TextReplacement,
        translator: TextEditTranslator
    ) {
        let characters = textView.string as NSString
        lineNumberRuler?.releaseLineStarts()
        editLoadedText { loaded in
            translator.updateLineStarts(
                &loaded.lineStarts, replacing: units, with: replacement, in: characters)
        }
        lineNumberRuler?.lineStarts = loadedText?.lineStarts
    }

    private var loadedText: LoadedText? {
        if case .loaded(let loaded) = loadState { return loaded }
        return nil
    }

    /// Changes the loaded text's indexes in place: `loadState` lets go of its copy first, so
    /// the arrays aren't copied whole (the edit costs the edit, not the file).
    private func editLoadedText(_ change: (inout LoadedText) -> Void) {
        guard case .loaded(var loaded) = loadState else { return }
        loadState = .loading
        change(&loaded)
        loadState = .loaded(loaded)
    }

    private func show(_ file: DecodedFile) {
        let text = NSMutableAttributedString(
            string: file.text.text, attributes: Self.textAttributes)
        for placeholder in file.text.placeholders {
            text.addAttribute(
                .backgroundColor, value: Self.placeholderBackground,
                range: NSRange(location: placeholder.unitOffset, length: 1))
        }
        textView.textStorage?.setAttributedString(text)
        loadState = .loaded(file.loaded)
        updateEditability()
        lineNumberRuler?.lineStarts = file.loaded.lineStarts
        fitWidthToLaidOutLines()
    }

    private func showFailure(_ error: any Error) {
        textView.textStorage?.setAttributedString(NSAttributedString())
        loadState = .failed(error)
        updateEditability()
        lineNumberRuler?.lineStarts = nil
    }
}
