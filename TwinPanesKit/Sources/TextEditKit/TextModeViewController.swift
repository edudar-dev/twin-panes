import AppKit
import TwinPanesCore
import WorkspaceKit

/// A file's text as the view shows it: the encoding it was decoded with and the map
/// between the view's UTF-16 offsets and the file's bytes after the byte order mark (D-d).
public struct LoadedText: Sendable {
    public let detection: EncodingDetection
    public internal(set) var byteMap: TextByteMap
    /// Where the lines start in the view's UTF-16 offsets (D-g).
    public internal(set) var lineStarts: LineStarts
    /// The longest line's bytes as UTF-8 in the decoded text (`TextModeLimits.lineByteCount`).
    public let longestLineByteCount: Int
    /// The line endings the file has: counted while decoding, then kept up to date by
    /// edits (D-j).
    public internal(set) var lineEndings: LineEndingCounts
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

/// What typing over several selections does to the file (D-e): every part of `replacements`
/// at once, sorted and not overlapping, in file bytes. The selection goes from
/// `selectionBefore`, the first selection's bytes, to `selectionAfter`, the caret after the
/// first part's new bytes: the session holds one selection (D-l).
public struct TextMultiByteEdit: Equatable, Sendable {
    public let replacements: [RangeReplacement]
    public let selectionBefore: Range<UInt64>
    public let selectionAfter: Range<UInt64>

    public init(
        replacements: [RangeReplacement], selectionBefore: Range<UInt64>,
        selectionAfter: Range<UInt64>
    ) {
        self.replacements = replacements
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

/// The text mode's view (D71, docs/spec/editors.md#editable-text-mode): a read-only TextKit 2 text view over a
/// file's decoded text, placeholders (D70) on a tinted background, lines wrapped to the view unless
/// `setWrapsLines(false)`.
@MainActor
public final class TextModeViewController: NSViewController, NSTextViewDelegate {
    /// The hex view's default font size, so switching modes keeps the text's size.
    static let fontSize: CGFloat = CGFloat(EditorSettings.defaultFontSize)
    /// Semantic, so it follows Light and Dark Mode; set as a storage attribute, so it is
    /// resolved when drawn.
    /// Behind every match of Find All.
    static let findHighlight = NSColor.findHighlightColor
    /// The text color on `findHighlight`: the highlight stays yellow in Dark Mode, where the
    /// label color would be unreadable on it.
    static let findHighlightText = NSColor.black
    static let placeholderBackground = NSColor.systemOrange.withAlphaComponent(0.3)

    /// Active font and colors applied to this text surface; updated live from `EditorPreferences`.
    public private(set) var editorFont: NSFont = .monospacedSystemFont(
        ofSize: TextModeViewController.fontSize, weight: .regular)
    public private(set) var editorColors = EditorColors.system
    /// Maximum file size scanned during automatic encoding detection.
    public var detectionByteLimit: UInt64 = TextModeLimits.fileByteCount
    /// Matches `VirtualTextView.inset` (top/bottom 4 pt, leading 8 pt) so switching between
    /// Quick View, Large-Text, and editable Text mode keeps consistent margins. Unwrapped,
    /// TextKit 2 sizes the view without the line fragment padding (spike finding), so the
    /// horizontal inset replaces the padding.
    private static let textInset = NSSize(width: 8, height: 4)
    /// A text container's size in the direction it doesn't limit.
    private static let unlimited = CGFloat.greatestFiniteMagnitude

    /// What `load` produces off the main actor: the text with its placeholders, and the
    /// encoding and map that go with it.
    private struct DecodedFile: Sendable {
        let loaded: LoadedText
        let text: DecodedText
    }

    private let composingView = ComposingTextView(usingTextLayoutManager: true)
    public var textView: NSTextView { composingView }
    public private(set) var loadState = TextLoadState.notLoaded
    /// How many loads have started.
    public private(set) var latestLoad = 0
    /// Counts what changes the text under a window being read: a load, an accepted edit,
    /// a composition, another window. A window read for an older count is dropped.
    private var contentGeneration = 0
    private var syntaxHighlighter: SyntaxHighlighter?
    /// The active syntax highlight mode for this text surface, or `nil` when uncolored.
    package private(set) var syntaxHighlightMode: SyntaxHighlightMode?
    /// Whether Markdown syntax colors are applied to the shared text surface.
    package var highlightsMarkdown: Bool { syntaxHighlightMode == .markdown }
    private var hasHighlightValidator = false
    /// How highlighting waits out typing; tests replace it before highlighting is enabled.
    var syntaxTypingPause = SyntaxHighlighter.typingPause

    /// Configures viewport syntax highlighting for Markdown or a structured format.
    package func setSyntaxHighlightMode(_ mode: SyntaxHighlightMode?) {
        guard mode != syntaxHighlightMode else { return }
        syntaxHighlightMode = mode
        if let mode {
            if let highlighter = syntaxHighlighter {
                highlighter.invalidate()
                highlighter.setTokenizer { mode.tokenize($0) }
            } else {
                let styling = SyntaxHighlighter(
                    textView: textView, mode: mode, pause: syntaxTypingPause)
                styling.setTheme(editorColors.theme)
                styling.findHighlights = { [weak self] in self?.highlightedUnits ?? [] }
                styling.findHighlightTextColor = { [weak self] in
                    self?.editorColors.findHighlightText ?? Self.findHighlightText
                }
                syntaxHighlighter = styling
                if hasHighlightValidator { installHighlightValidator() }
            }
            highlightShownText()
        } else {
            syntaxHighlighter?.invalidate()
            // Dropping the syntax colors also dropped the find text color. With no highlights
            // there is nothing to restore, and repainting would rebuild every fragment.
            if !highlightedUnits.isEmpty { repaintHighlights() }
        }
    }

    /// Shares the loaded TextKit surface with Markdown without changing its editing state.
    package func setMarkdownSourceHighlighting(_ enabled: Bool) {
        setSyntaxHighlightMode(enabled ? .markdown : nil)
    }

    func finishSyntaxHighlighting() async {
        await syntaxHighlighter?.finish()
    }

    func finishMarkdownHighlighting() async {
        await finishSyntaxHighlighting()
    }

    /// After an edit: waits out the typing debounce.
    private func scheduleSyntaxHighlighting() {
        guard canHighlightSyntax else { return }
        syntaxHighlighter?.schedule()
    }

    /// For text just loaded, or highlighting just turned on.
    private func highlightShownText() {
        guard canHighlightSyntax else { return }
        syntaxHighlighter?.highlightNow()
    }

    private var canHighlightSyntax: Bool {
        guard syntaxHighlightMode != nil, case .loaded = loadState else { return false }
        return composition == nil && pendingMapEdit == nil
    }
    /// Set while `apply` changes the storage: the selection moves then are not announced
    /// until the indexes match.
    private var isReplacingShownText = false
    /// The edit in flight, until `textDidChange`: a single replacement's map half waits for
    /// the changed storage, and the selection must not be announced before both indexes are
    /// current.
    private var pendingMapEdit: PendingMapEdit?
    private enum PendingMapEdit {
        case single(
            units: Range<Int>, replacement: TextReplacement, translator: TextEditTranslator,
            finalLineEnding: String?, decodeAgain: NeighbourUnits?)
        case indexesUpdated
    }
    /// An input method's composition in progress (D-e): what its marked text replaced.
    private struct Composition {
        /// Where the marked text started, in the text before the composition.
        let units: NSRange
        let replacedText: NSAttributedString
        let selection: NSRange
        let storageLength: Int
    }
    /// While set, the storage holds the marked text and the indexes still describe the text
    /// without it.
    private var composition: Composition?
    private var isAbandoningComposition = false
    /// Whether lines wrap to the view's width (D-g); unwrapped, the view scrolls
    /// horizontally.
    public private(set) var wrapsLines = true
    /// Called on the main actor when a load, an edit or a synchronisation begins changing
    /// the shown text, after the highlights are dropped.
    public var onContentChange: (@MainActor () -> Void)?
    /// Called on the main actor after `textView.string` reflects a load, edit, or window sync.
    public var onShownTextChange: (@MainActor () -> Void)?
    /// Called on the main actor whenever the selection or the cursor moves, or typing
    /// changes the text.
    public var onSelectionChange: (@MainActor () -> Void)?
    /// Called on the main actor when the visible viewport scrolls, with the 1-based top line.
    public var onViewportScroll: (@MainActor (Double) -> Void)?
    /// Whether the owner lets the text be edited (the session isn't read-only). The view is
    /// editable only while this holds and a load has finished.
    public var canEdit = false {
        didSet { updateEditability() }
    }
    /// Offers the owner a typing edit before the storage changes. Returns whether the
    /// session took it; if not, the storage stays as it was.
    public var onEdit: (@MainActor (TextByteEdit) -> Bool)?
    /// Offers the owner an edit over several selections as one step, before the storage
    /// changes. Returns whether the session took it; without it, such edits are refused.
    public var onMultiEdit: (@MainActor (TextMultiByteEdit) -> Bool)?
    /// Undo and Redo from the menu or the keyboard while the text view has focus, and
    /// whether each is available. The owner's history answers; the view keeps none (D-e).
    public var onUndo: (@MainActor () -> Void)? {
        get { composingView.onUndo }
        set { composingView.onUndo = newValue }
    }
    public var onRedo: (@MainActor () -> Void)? {
        get { composingView.onRedo }
        set { composingView.onRedo = newValue }
    }
    public var canUndo: (@MainActor () -> Bool)? {
        get { composingView.canUndo }
        set { composingView.canUndo = newValue }
    }
    public var canRedo: (@MainActor () -> Bool)? {
        get { composingView.canRedo }
        set { composingView.canRedo = newValue }
    }
    /// The owner's current version of the file, read when an edit leaves bytes that decode
    /// differently from the text typed (`decodeNeighbourhoodAgain`).
    public var currentBytes: (@MainActor () -> (any ByteReading)?)?
    /// How many times typing needed the neighbouring bytes decoded again.
    private(set) var neighbourhoodDecodeCount = 0
    /// Called when typing was refused because the file's encoding can't hold a character.
    public var onRefusedInput: (@MainActor (UnencodableCharacter) -> Void)?

    public init() {
        super.init(nibName: nil, bundle: nil)
        configureTextView()
        textView.delegate = self
        newRows.surface = self
        composingView.onCompositionMayHaveEnded = { [weak self] in
            self?.finishCompositionIfEnded()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func loadView() {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        fillScroller(of: scrollView)
        let ruler = LineNumberRuler(textView: textView, scrollView: scrollView)
        ruler.gutterTextColor = editorColors.gutterText
        ruler.gutterBackgroundColor = editorColors.gutterBackground
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        view = scrollView
        applyWrapping()
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(viewResized), name: NSView.frameDidChangeNotification,
            object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(viewportMoved), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(textChanged),
            name: NSTextStorage.didProcessEditingNotification, object: textView.textStorage)
    }

    /// A legacy scroller draws its track over the scroll view's background, not the text's.
    private func fillScroller(of scrollView: NSScrollView) {
        let color: NSColor =
            editorColors.theme == .system ? .controlBackgroundColor : editorColors.background
        // Assigning even the same color invalidates the clip view behind a large text.
        if scrollView.backgroundColor != color { scrollView.backgroundColor = color }
    }

    var lineNumberRuler: LineNumberRuler? {
        (view as? NSScrollView)?.verticalRulerView as? LineNumberRuler
    }

    private var loadedLineNumberRuler: LineNumberRuler? {
        (viewIfLoaded as? NSScrollView)?.verticalRulerView as? LineNumberRuler
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [
            .font: editorFont,
            .foregroundColor: editorColors.text,
            .paragraphStyle: TextLineMetrics.paragraphStyle(for: editorFont),
        ]
    }

    /// Applies updated font and color preferences live without modifying the session,
    /// dirty state, selection, or undo history.
    public func applyAppearance(font: NSFont, colors: EditorColors) {
        let fontChanged = editorFont != font
        let textColorChanged = editorColors.text != colors.text
        let themeChanged = editorColors.theme != colors.theme
        let colorsChanged = editorColors != colors
        guard fontChanged || colorsChanged else { return }
        let highlightChanged =
            editorColors.findHighlight != colors.findHighlight
            || editorColors.findHighlightText != colors.findHighlightText
        let needsHighlightRepaint = highlightChanged && !highlightedUnits.isEmpty
        editorFont = font
        editorColors = colors
        waitingDots.color = colors.gutterText
        textView.backgroundColor = colors.background
        if let scrollView { fillScroller(of: scrollView) }
        textView.drawsBackground = true
        textView.insertionPointColor = colors.text
        textView.selectedTextAttributes = [.backgroundColor: colors.selection]
        composingView.inactiveSelection = colors.theme == .system ? nil : colors.unfocusedSelection
        textView.defaultParagraphStyle = TextLineMetrics.paragraphStyle(for: font)
        textView.typingAttributes = textAttributes
        if (fontChanged || textColorChanged), let storage = textView.textStorage, storage.length > 0
        {
            let layout = textView.textLayoutManager
            let anchor = layout.flatMap { topVisibleFragment(in: $0) }
            if needsHighlightRepaint, let layout {
                if !hasHighlightValidator { installHighlightValidator() }
                clearPaintedHighlightAttributes(in: layout)
            }
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            if fontChanged {
                storage.addAttribute(.font, value: font, range: fullRange)
                storage.addAttribute(
                    .paragraphStyle, value: TextLineMetrics.paragraphStyle(for: font),
                    range: fullRange)
            }
            if textColorChanged {
                storage.addAttribute(.foregroundColor, value: colors.text, range: fullRange)
            }
            if needsHighlightRepaint {
                storage.edited(.editedAttributes, range: fullRange, changeInLength: 0)
            }
            storage.endEditing()
            if let anchor, let layout { restoreScroll(to: anchor, in: layout) }
        } else if needsHighlightRepaint {
            repaintHighlights()
        }
        if themeChanged {
            syntaxHighlighter?.setTheme(colors.theme)
        }
        loadedLineNumberRuler?.gutterTextColor = colors.gutterText
        loadedLineNumberRuler?.gutterBackgroundColor = colors.gutterBackground
        if fontChanged {
            loadedLineNumberRuler?.needsDisplay = true
            fitWidthToLaidOutLines()
        }
        textView.needsDisplay = true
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
        textView.backgroundColor = editorColors.background
        textView.drawsBackground = true
        textView.insertionPointColor = editorColors.text
        textView.selectedTextAttributes = [.backgroundColor: editorColors.selection]
        composingView.inactiveSelection =
            editorColors.theme == .system ? nil : editorColors.unfocusedSelection
        textView.defaultParagraphStyle = TextLineMetrics.paragraphStyle(for: editorFont)
        textView.typingAttributes = textAttributes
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
        await load(source, request: .detect)
    }

    /// How a load picks the encoding it decodes in.
    private enum EncodingRequest {
        case detect
        case given(EncodingDetection)
        case forced(TextEncoding)
    }

    private func load(_ source: any ByteReading, request: EncodingRequest) async {
        abandonComposition()
        noteContentChange()
        latestLoad += 1
        let thisLoad = latestLoad
        loadState = .loading
        updateEditability()
        let limit = detectionByteLimit
        let result = await Self.decodeOffMain(source, request: request, detectionLimit: limit)
        guard thisLoad == latestLoad else { return }
        switch result {
        case .success(let file): show(file)
        case .failure(let error): showFailure(error)
        }
    }

    /// Reads `source` as `detection` says instead of detecting the encoding; otherwise as
    /// `load(_:)`.
    public func load(_ source: any ByteReading, as detection: EncodingDetection) async {
        await load(source, request: .given(detection))
    }

    /// Reads `source` as `encoding`, whatever its bytes say (Text › Encoding, D-i): a byte
    /// order mark that belongs to `encoding` stays outside the text, any other bytes are
    /// text. Otherwise as `load(_:)`.
    public func load(_ source: any ByteReading, readAs encoding: TextEncoding) async {
        await load(source, request: .forced(encoding))
    }

    /// Puts the text of a changed window of the file in place of the text of the old
    /// window, in one storage edit that the owner isn't told of (D-e). `window` is
    /// `TextTreeDiff`'s, for the version the view shows and `snapshot`, the new version;
    /// the encoding and the byte order mark stay the loaded ones. Reads at most
    /// `TextTreeDiff.cheapWindowByteCount` bytes, off the main actor.
    ///
    /// The selection and the scroll position outside the window are kept: an end of the
    /// selection before the window stays, one after it shifts by the change in length, and
    /// one inside it moves to the window's start. A composition in progress is abandoned
    /// first, as `load` does.
    ///
    /// Returns whether the view shows the new version now. On false nothing changed and
    /// the caller decodes again with `load`: the view isn't loaded, an edit is in flight,
    /// the window doesn't fit the shown text, the bytes couldn't be read, or the content
    /// changed while they were read (a later `load`, `apply` or typing). `loadState` stays
    /// `.loaded` and `isEditable` is untouched.
    public func apply(_ window: TextWindow, from snapshot: any ByteReading) async -> Bool {
        guard case .loaded(let loaded) = loadState, pendingMapEdit == nil else { return false }
        revertComposition()
        guard window.newBytes.count <= TextTreeDiff.cheapWindowByteCount,
            window.oldBytes.lowerBound == window.newBytes.lowerBound,
            window.newBytes.upperBound <= snapshot.length
        else { return false }
        noteContentChange(invalidateSyntax: false)
        let thisContent = contentGeneration
        let encoding = loaded.detection.encoding
        let decoded = await Self.decodeWindowOffMain(
            snapshot, window.newBytes, as: encoding)
        guard thisContent == contentGeneration, let decoded else { return false }
        return replaceShownText(of: window.oldBytes, with: decoded) { selections, units, change in
            selections.map { Self.selection($0, afterReplacing: units, lengthChange: change) }
        }
    }

    /// Nil when the bytes can't be read, or fewer came than the window holds; the caller
    /// decodes the whole file then, which reports what went wrong.
    private nonisolated static func decodeWindowOffMain(
        _ source: any ByteReading, _ bytes: Range<UInt64>, as encoding: TextEncoding
    ) async -> DecodedText? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = try? source.readSequential(bytes)
                guard let data, UInt64(data.count) == bytes.count else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: TextDecoder.decode(data, as: encoding))
            }
        }
    }

    /// Replaces the characters `oldBytes` (file offsets) stand for with `decoded`, and brings
    /// the indexes along. Does nothing when the offsets don't start and end characters.
    /// `movedSelections` answers where the selections go, given where they were, the units
    /// replaced and the change in length; the indexes are current when it runs.
    private func replaceShownText(
        of oldBytes: Range<UInt64>, with decoded: DecodedText,
        movedSelections: ([NSRange], Range<Int>, Int) -> [NSRange]
    ) -> Bool {
        guard case .loaded(let loaded) = loadState, let storage = textView.textStorage,
            let units = shownUnits(of: oldBytes, in: loaded, storage: storage)
        else { return false }
        let selections = textView.selectedRanges.map { $0.rangeValue }
        let clipView = scrollView?.contentView
        let scrollOrigin = clipView?.bounds.origin
        let replacement = attributedText(of: decoded)
        let lengthChange = decoded.text.utf16.count - units.count

        let lineEndingChange = TextEdit([TextReplacement(units, with: decoded.text)])
            .map { LineEndingChange(of: $0, in: storage.mutableString) }
        isReplacingShownText = true
        lineNumberRuler?.releaseLineStarts()
        editLoadedText { loaded in
            if let lineEndingChange { loaded.lineEndings.apply(lineEndingChange) }
            loaded.lineStarts.replaceRange(
                units, withText: decoded.text, in: storage.mutableString)
        }
        syntaxHighlighter?.shiftTokens(editedRange: NSRange(units), changeInLength: lengthChange)
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(units), with: replacement)
        storage.endEditing()
        editLoadedText { loaded in
            loaded.byteMap.replace(units: units, with: decoded, in: storage.mutableString)
        }
        lineNumberRuler?.lineStarts = self.loadedText?.lineStarts
        textView.selectedRanges = movedSelections(selections, units, lengthChange).map {
            NSValue(range: $0)
        }
        if let scrollView, let clipView, clipView.bounds.origin != scrollOrigin {
            clipView.scroll(to: scrollOrigin ?? .zero)
            scrollView.reflectScrolledClipView(clipView)
        }
        isReplacingShownText = false
        fitWidthToLaidOutLines()
        scheduleSyntaxHighlighting()
        onShownTextChange?()
        onSelectionChange?()
        return true
    }

    /// The characters the file bytes `oldBytes` are, by the map of the text shown; nil if
    /// they aren't whole characters of it.
    private func shownUnits(
        of oldBytes: Range<UInt64>, in loaded: LoadedText, storage: NSTextStorage
    ) -> Range<Int>? {
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        guard storage.length == loaded.byteMap.unitCount, oldBytes.lowerBound >= skip,
            oldBytes.upperBound - skip <= UInt64(loaded.byteMap.byteCount)
        else { return nil }
        let characters = storage.mutableString
        let bytes = Int(oldBytes.lowerBound - skip)..<Int(oldBytes.upperBound - skip)
        let start = loaded.byteMap.unitOffset(forByte: bytes.lowerBound, in: characters)
        let end = loaded.byteMap.unitOffset(forByte: bytes.upperBound, in: characters)
        let units = start..<end
        let startsCharacter = loaded.byteMap.byteOffset(forUnit: units.lowerBound, in: characters)
        let endsCharacter = loaded.byteMap.byteOffset(forUnit: units.upperBound, in: characters)
        guard startsCharacter == bytes.lowerBound, endsCharacter == bytes.upperBound else {
            return nil
        }
        return units
    }

    private static func selection(
        _ selection: NSRange, afterReplacing units: Range<Int>, lengthChange: Int
    ) -> NSRange {
        func moved(_ unit: Int) -> Int {
            if unit <= units.lowerBound { return unit }
            return unit >= units.upperBound ? unit + lengthChange : units.lowerBound
        }
        let start = moved(selection.location)
        return NSRange(location: start, length: moved(NSMaxRange(selection)) - start)
    }

    /// Runs on a dispatch queue, not Swift concurrency's few threads: reading blocks on
    /// disk I/O.
    private nonisolated static func decodeOffMain(
        _ source: any ByteReading, request: EncodingRequest, detectionLimit: UInt64
    ) async -> Result<DecodedFile, any Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: Result {
                        try decode(source, request: request, detectionLimit: detectionLimit)
                    })
            }
        }
    }

    private nonisolated static func decode(
        _ source: any ByteReading, request: EncodingRequest, detectionLimit: UInt64
    ) throws -> DecodedFile {
        let detection: EncodingDetection
        switch request {
        case .detect: detection = try EncodingDetector.detect(source, limit: detectionLimit)
        case .given(let given): detection = given
        case .forced(let encoding): detection = try EncodingDetector.detect(source, as: encoding)
        }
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
        let wasAtEnd = staysAtEnd
        applyWrapping()
        if wasAtEnd {
            // Placing the dots lays text out, which moves the end; so scroll afterwards too.
            scrollToEnd()
            placeWaitingDots()
            scrollToEnd()
        } else {
            textView.scrollRangeToVisible(textView.selectedRange())
        }
        // Text that still fits moves without a scroll or an edit to place the dots by.
        placeWaitingDots()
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

    override public func viewDidLayout() {
        super.viewDidLayout()
        composingView.refreshSelectionFill()
        syntaxHighlighter?.viewportChanged()
        scheduleHighlightViewportRefresh()
    }

    @objc private func viewportMoved(_ notification: Notification) {
        composingView.refreshSelectionFill()
        trackEnd()
        placeWaitingDots()
        newRows.refresh()
        guard !isRestoringScroll else { return }
        fitWidthToLaidOutLines()
        syntaxHighlighter?.viewportChanged()
        scheduleHighlightViewportRefresh()
        onViewportScroll?(topVisibleLine)
    }

    /// The position at the top edge of the viewport: the 1-based line number, plus how far
    /// down that line's height the edge is, so a wrapped line advances as it scrolls.
    public var topVisibleLine: Double {
        guard case .loaded(let loaded) = loadState,
            let layout = textView.textLayoutManager,
            let content = layout.textContentManager
        else { return 1 }
        if !textView.visibleRect.isEmpty {
            layout.textViewportLayoutController.layoutViewport()
        }
        let top = textView.visibleRect.minY - textView.textContainerOrigin.y
        let point = CGPoint(x: textView.textContainer?.lineFragmentPadding ?? 0, y: max(0, top))
        guard let fragment = layout.textLayoutFragment(for: point) else { return 1 }
        let offset = content.offset(
            from: layout.documentRange.location, to: fragment.rangeInElement.location)
        let lineIndex = loaded.lineStarts.lineIndex(forUnit: offset)
        guard let extent = verticalExtent(ofLine: lineIndex, in: loaded.lineStarts),
            extent.upperBound > extent.lowerBound
        else { return Double(lineIndex + 1) }
        let fraction = (top - extent.lowerBound) / (extent.upperBound - extent.lowerBound)
        return Double(lineIndex + 1) + Double(min(max(0, fraction), 1))
    }

    /// Restoring a hidden viewport can revise estimated heights above it. Check the
    /// position after each layout and stop if the clip view cannot scroll any further.
    func restoreVisibleLine(_ line: Double) {
        guard let clip = scrollView?.contentView else { return }
        // Subpixel rounding can leave a small fraction of a line after scrolling.
        let lineTolerance = 0.01
        for _ in 0..<Self.maxScrollSettlingPasses {
            if abs(topVisibleLine - line) < lineTolerance { break }
            let previousY = clip.bounds.minY
            scrollToLine(line)
            if clip.bounds.minY == previousY { break }
        }
    }

    /// Scrolls the viewport to a position in `topVisibleLine`'s terms without moving the caret.
    public func scrollToLine(_ line: Double) {
        guard line.isFinite, case .loaded(let loaded) = loadState, let scrollView else { return }
        let lineCount = max(1, loaded.lineStarts.lineCount)
        let clampedLine = min(max(1, line), Double(lineCount + 1))
        let wholeLine = min(Int(clampedLine), lineCount)
        let fraction = clampedLine - Double(wholeLine)
        guard let extent = verticalExtent(ofLine: wholeLine - 1, in: loaded.lineStarts) else {
            return
        }
        let targetY =
            textView.textContainerOrigin.y + extent.lowerBound
            + (extent.upperBound - extent.lowerBound) * fraction
        let clipView = scrollView.contentView
        let maxY = max(0, textView.frame.height - clipView.bounds.height)
        let clampedY = min(max(0, targetY), maxY)
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: clampedY))
        scrollView.reflectScrolledClipView(clipView)
    }

    let waitingDots = WaitingDotsView()
    let newRows = NewRowPresenter()

    package var textLength: Int { textView.textStorage?.length ?? 0 }

    /// Marks the text from `length` on, which a followed file just gained.
    package func markAppended(from length: Int) {
        guard followsEnd, length >= 0, textLength > length, let text = textView.textStorage?.string
        else { return }
        var start = length
        // A line break added to an unfinished row leaves that row as it was.
        let units = text.utf16
        let lineFeed: UInt16 = 0x0A
        let carriageReturn: UInt16 = 0x0D
        var index = units.index(units.startIndex, offsetBy: start)
        if start > 0, units[units.index(before: index)] != lineFeed {
            if units[index] == carriageReturn { units.formIndex(after: &index); start += 1 }
            if index < units.endIndex, units[index] == lineFeed { start += 1 }
        }
        guard textLength > start else { return }
        newRows.append(UInt64(start)..<UInt64(textLength))
    }

    /// Forgets the marks of a text that was replaced.
    package func resetNewRows() { newRows.reset() }

    private(set) lazy var scrollToEndButton = ScrollToEndButton.install(in: view) {
        [weak self] in
        // Already in view, the end posts no scroll to resume following from.
        self?.staysAtEnd = true
        self?.scrollToEnd()
    }

    /// While set, scrolling decides whether the view stays at the end; a resize does not.
    package var followsEnd = false {
        didSet {
            guard followsEnd != oldValue else { return }
            staysAtEnd = followsEnd
            keepRoomForDots()
            if !followsEnd { newRows.reset() }
            trackedViewSize = scrollView?.contentView.bounds.size ?? .zero
            showScrollToEnd()
        }
    }
    /// Whether text that arrives is to be scrolled to.
    package private(set) var staysAtEnd = false {
        didSet {
            showScrollToEnd()
            placeWaitingDots()
        }
    }
    private var trackedViewSize = NSSize.zero

    private func showScrollToEnd() {
        guard isViewLoaded else { return }
        scrollToEndButton.isHidden = !followsEnd || staysAtEnd
    }

    /// A strip under the text, scrolled into view with the end, for the dots.
    private func keepRoomForDots() {
        guard let scrollView else { return }
        scrollView.automaticallyAdjustsContentInsets = !followsEnd
        scrollView.contentInsets = NSEdgeInsets(
            top: 0, left: 0, bottom: followsEnd ? WaitingDotsView.stripHeight : 0, right: 0)
    }

    /// Under the last line, moving with it, at the left edge of the text.
    private func placeWaitingDots() {
        guard followsEnd, staysAtEnd, let scrollView,
            let layout = textView.textLayoutManager
        else { return waitingDots.hide() }
        layout.textViewportLayoutController.layoutViewport()
        let textBottom = NSPoint(
            x: 0,
            y: textView.textContainerOrigin.y + layout.usageBoundsForTextContainer.maxY)
        // Not converted from the text view, which scrolls sideways when lines don't wrap.
        let gutterEdge = lineNumberRuler?.frame.maxX ?? scrollView.contentView.frame.minX
        waitingDots.color = editorColors.gutterText
        waitingDots.show(
            under: textView.convert(textBottom, to: scrollView).y,
            from: gutterEdge + textView.textContainerOrigin.x
                + (textView.textContainer?.lineFragmentPadding ?? 0),
            in: scrollView)
    }

    /// The text changed under a view that did not move.
    @objc private func textChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.placeWaitingDots()
                self?.newRows.refresh()
            }
        }
    }

    private func trackEnd() {
        guard followsEnd, let size = scrollView?.contentView.bounds.size,
            size == trackedViewSize
        else { return }
        staysAtEnd = isScrolledToEnd
    }

    /// A resize moves the end out of view without anyone having scrolled.
    @objc private func viewResized(_ notification: Notification) {
        guard followsEnd, let size = scrollView?.contentView.bounds.size,
            size != trackedViewSize
        else { return }
        trackedViewSize = size
        // A paused view that now shows the end is at the end.
        if !staysAtEnd && isScrolledToEnd { staysAtEnd = true }
        guard staysAtEnd else { return }
        scrollToEnd()
        placeWaitingDots()
        // Once more after the text has wrapped to its new width.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                if self?.staysAtEnd == true { self?.scrollToEnd() }
            }
        }
    }

    /// Whether the last line is in view, to within a line.
    package var isScrolledToEnd: Bool {
        guard let scrollView else { return true }
        let slack = TextLineMetrics.lineHeight(for: textView.font ?? VirtualTextView.defaultFont)
        return scrollView.contentView.bounds.maxY >= textView.frame.maxY - slack
    }

    /// Shows the last line without moving the caret or scrolling sideways.
    ///
    /// Scrolls the clip view rather than asking `NSTextView` for the end of the text, which
    /// it goes on doing in later layouts, after the user has scrolled away.
    package func scrollToEnd() {
        guard let scrollView, let layout = textView.textLayoutManager else { return }
        let clipView = scrollView.contentView
        for _ in 0..<Self.maxScrollSettlingPasses {
            layout.ensureLayout(for: NSTextRange(location: layout.documentRange.endLocation))
            layout.textViewportLayoutController.layoutViewport()
            let below = NSPoint(x: clipView.bounds.origin.x, y: textView.frame.maxY)
            let target = clipView.constrainBoundsRect(
                NSRect(origin: below, size: clipView.bounds.size)
            ).origin
            guard abs(clipView.bounds.origin.y - target.y) >= 1 else { break }
            clipView.scroll(to: target)
            scrollView.reflectScrolledClipView(clipView)
            layout.textViewportLayoutController.layoutViewport()
        }
    }

    /// The top and bottom of line `lineIndex` in text container coordinates, laying out its
    /// first and last paragraphs. A line holds several when it contains U+2029.
    private func verticalExtent(
        ofLine lineIndex: Int, in lineStarts: LineStarts
    ) -> ClosedRange<CGFloat>? {
        guard let layout = textView.textLayoutManager,
            let content = layout.textContentManager,
            let start = lineStarts.lineStart(of: lineIndex)
        else { return nil }
        func frame(atUnit unit: Int) -> CGRect? {
            guard let location = content.location(layout.documentRange.location, offsetBy: unit)
            else { return nil }
            layout.ensureLayout(for: NSTextRange(location: location))
            return layout.textLayoutFragment(for: location)?.layoutFragmentFrame
        }
        guard let first = frame(atUnit: start) else { return nil }
        let last = lineStarts.lineStart(of: lineIndex + 1).flatMap { frame(atUnit: $0 - 1) }
        return first.minY...max(first.maxY, last?.maxY ?? first.maxY)
    }

    // MARK: Find (docs/spec/editors.md#in-file-find-and-replace)

    /// Find All's highlights, as a TextKit rendering attribute: the storage is untouched,
    /// and any content change drops them.
    public private(set) var highlightedUnits: [Range<Int>] = []
    /// Exact UTF-16 ranges that received highlight rendering attributes, so clearing only
    /// removes what was painted instead of walking the whole `documentRange` (~174 ms per
    /// attribute on a 16 MiB file in TextKit 2).
    private var paintedHighlightRanges: Set<Range<Int>> = []
    private static let maxTrackedPaintedRanges = 2_000
    private var paintedRangesOverflowed = false
    private var paintedHighlightViewport: NSTextRange?
    private var highlightViewportRefresh: Task<Void, Never>?

    /// The shown text, placeholders included; find ranges are UTF-16 offsets into it.
    public var shownText: String { textView.string }

    public var selectedUnits: Range<Int> {
        let selection = textView.selectedRange()
        return selection.location..<(selection.location + selection.length)
    }

    /// Selects `units` of the shown text and scrolls it into view.
    public func select(units: Range<Int>) {
        let range = NSRange(location: units.lowerBound, length: units.count)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    /// Replaces the highlights with `units` (sorted, within the shown text).
    public func highlight(_ units: [Range<Int>]) {
        // A search that finds nothing must not rebuild every fragment to paint nothing.
        guard !units.isEmpty else { return clearHighlights() }
        // The same matches are already painted; rebuilding the fragments would change nothing.
        guard units != highlightedUnits else { return }
        highlightedUnits = units
        repaintHighlights()
    }

    public func clearHighlights() {
        guard !highlightedUnits.isEmpty else { return }
        highlightedUnits = []
        repaintHighlights()
    }

    /// Updates Find All rendering attributes directly and marks TextKit 2's per-paragraph
    /// subviews for redraw (#201) without editing `NSTextStorage`, avoiding the full
    /// fragment rebuild that stalls unwrapped large files (#185). The validator stays
    /// installed so newly laid-out fragments receive highlights too.
    private func repaintHighlights() {
        guard let layout = textView.textLayoutManager else { return }
        if !hasHighlightValidator { installHighlightValidator() }
        paintedHighlightViewport = nil
        clearPaintedHighlightAttributes(in: layout)
        // Markdown and structured styling also paint foreground colors; dropping the
        // cached viewport range ensures scrolled-to fragments restore syntax colors.
        syntaxHighlighter?.clearPaintedViewport()
        if let viewport = currentHighlightViewport(in: layout) {
            syntaxHighlighter?.render(in: viewport, using: layout)
            paintHighlights(in: viewport, using: layout)
            paintedHighlightViewport = viewport
        }
        SyntaxHighlighter.redrawText(in: textView)
    }

    private func clearPaintedHighlightAttributes(in layout: NSTextLayoutManager) {
        defer {
            paintedHighlightRanges.removeAll(keepingCapacity: true)
            paintedRangesOverflowed = false
        }
        if paintedRangesOverflowed {
            layout.removeRenderingAttribute(.backgroundColor, for: layout.documentRange)
            layout.removeRenderingAttribute(.foregroundColor, for: layout.documentRange)
            return
        }
        guard let content = layout.textContentManager else { return }
        let origin = layout.documentRange.location
        for range in paintedHighlightRanges {
            guard let from = content.location(origin, offsetBy: range.lowerBound),
                let to = content.location(from, offsetBy: range.count),
                let textRange = NSTextRange(location: from, end: to)
            else { continue }
            layout.removeRenderingAttribute(.backgroundColor, for: textRange)
            layout.removeRenderingAttribute(.foregroundColor, for: textRange)
        }
    }

    private func currentHighlightViewport(in layout: NSTextLayoutManager) -> NSTextRange? {
        layout.textViewportLayoutController.viewportRange
            ?? layout.textLayoutFragment(for: layout.documentRange.location)?.rangeInElement
    }

    private func scheduleHighlightViewportRefresh() {
        guard !highlightedUnits.isEmpty, highlightViewportRefresh == nil else { return }
        highlightViewportRefresh = Task { [weak self] in
            self?.paintHighlightViewport()
            self?.highlightViewportRefresh = nil
        }
    }

    private func paintHighlightViewport() {
        guard !highlightedUnits.isEmpty, let layout = textView.textLayoutManager,
            let viewport = currentHighlightViewport(in: layout),
            viewport != paintedHighlightViewport
        else { return }
        paintedHighlightViewport = viewport
        paintHighlights(in: viewport, using: layout)
        SyntaxHighlighter.redrawText(in: textView)
    }

    /// The text at the top of the visible rect and how far the rect sits below its fragment.
    private struct ScrollAnchor {
        let location: NSTextLocation
        let offset: CGFloat
    }

    private func topVisibleFragment(in layout: NSTextLayoutManager) -> ScrollAnchor? {
        let top = textView.visibleRect.minY
        let containerY = top - textView.textContainerOrigin.y
        let point = CGPoint(x: 0, y: max(0, containerY))
        guard let fragment = layout.textLayoutFragment(for: point) else { return nil }
        return ScrollAnchor(
            location: fragment.rangeInElement.location,
            offset: containerY - fragment.layoutFragmentFrame.minY)
    }

    /// Scroll-position corrections allowed while the estimated fragment heights settle.
    private static let maxScrollSettlingPasses = 4

    /// Set while the scroll is restored, so the bounds changes it causes don't each trigger
    /// a viewport layout.
    private var isRestoringScroll = false

    /// Rebuilding every fragment re-estimates the height above the viewport, which would
    /// leave different text under an unchanged scroll origin. Laying the viewport out at the
    /// new origin can move the anchor again, so the target is recomputed until it holds.
    private func restoreScroll(to anchor: ScrollAnchor, in layout: NSTextLayoutManager) {
        guard let clip = textView.enclosingScrollView?.contentView else { return }
        isRestoringScroll = true
        defer { isRestoringScroll = false }
        for _ in 0..<Self.maxScrollSettlingPasses {
            layout.ensureLayout(for: NSTextRange(location: anchor.location))
            guard let fragment = layout.textLayoutFragment(for: anchor.location) else { return }
            let wanted = NSPoint(
                x: clip.bounds.origin.x,
                y: fragment.layoutFragmentFrame.minY + anchor.offset
                    + textView.textContainerOrigin.y)
            let target = clip.constrainBoundsRect(NSRect(origin: wanted, size: clip.bounds.size))
                .origin
            guard abs(clip.bounds.origin.y - target.y) >= 1 else { break }
            clip.scroll(to: target)
            textView.enclosingScrollView?.reflectScrolledClipView(clip)
            layout.textViewportLayoutController.layoutViewport()
        }
        fitWidthToLaidOutLines()
    }

    /// Chains onto the validator already installed (Markdown's), which is replaced.
    private func installHighlightValidator() {
        hasHighlightValidator = true
        let earlier = textView.textLayoutManager?.renderingAttributesValidator
        textView.textLayoutManager?.renderingAttributesValidator = { [weak self] layout, fragment in
            earlier?(layout, fragment)
            MainActor.assumeIsolated {
                self?.paintHighlights(in: fragment.rangeInElement, using: layout)
            }
        }
    }

    /// Paints the highlights that intersect `fragment`, as the validator is asked per fragment.
    private func paintHighlights(in fragment: NSTextRange, using layout: NSTextLayoutManager) {
        guard !highlightedUnits.isEmpty, let content = layout.textContentManager else { return }
        let origin = layout.documentRange.location
        let start = content.offset(from: origin, to: fragment.location)
        let end = start + content.offset(from: fragment.location, to: fragment.endLocation)
        var low = 0
        var high = highlightedUnits.count
        while low < high {
            let middle = low + (high - low) / 2
            if highlightedUnits[middle].upperBound <= start {
                low = middle + 1
            } else {
                high = middle
            }
        }
        while low < highlightedUnits.count, highlightedUnits[low].lowerBound < end {
            let range = highlightedUnits[low]
            let lower = max(start, range.lowerBound)
            let upper = min(end, range.upperBound)
            if let from = content.location(fragment.location, offsetBy: lower - start),
                let to = content.location(from, offsetBy: upper - lower),
                let textRange = NSTextRange(location: from, end: to)
            {
                layout.addRenderingAttribute(
                    .backgroundColor, value: editorColors.findHighlight, for: textRange)
                layout.addRenderingAttribute(
                    .foregroundColor, value: editorColors.findHighlightText, for: textRange)
                recordPaintedHighlight(lower..<upper)
            }
            low += 1
        }
    }

    private func recordPaintedHighlight(_ range: Range<Int>) {
        guard !paintedRangesOverflowed else { return }
        if paintedHighlightRanges.contains(range) { return }
        if paintedHighlightRanges.count < Self.maxTrackedPaintedRanges {
            paintedHighlightRanges.insert(range)
        } else {
            paintedRangesOverflowed = true
            paintedHighlightRanges.removeAll(keepingCapacity: false)
        }
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        composingView.refreshSelectionFill()
        // Typing moves the cursor before `textDidChange` brings the indexes up to date, and
        // composing leaves them describing the text without the marked text.
        guard pendingMapEdit == nil, composition == nil, !isReplacingShownText else { return }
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

    /// Offers the edit to the owner as byte edits: one replacement through `onEdit`, several
    /// (a multi-selection edit) as one step through `onMultiEdit`. Refuses what the encoding
    /// can't hold and what the owner refuses.
    public func textView(
        _ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue],
        replacementStrings: [String]?
    ) -> Bool {
        guard let replacementStrings else { return true }  // attributes only
        guard canEdit, case .loaded(let loaded) = loadState,
            let edit = Self.sortedEdit(affectedRanges, replacementStrings)
        else {
            NSSound.beep()
            return false
        }
        // The cursor's neighbours may be placeholders, whose tint typed text mustn't take.
        textView.typingAttributes = textAttributes
        if composition != nil { return true }
        if composingView.isSettingMarkedText { return beginComposition(over: affectedRanges) }
        let translator = TextEditTranslator(
            encoding: loaded.detection.encoding,
            byteOrderMarkLength: loaded.detection.byteOrderMarkLength)
        let characters = textView.string as NSString
        let byteEdits: [RangeReplacement]
        switch translator.translate(edit, in: characters, map: loaded.byteMap) {
        case .success(let translated): byteEdits = translated
        case .failure(let unencodable):
            NSSound.beep()
            onRefusedInput?(unencodable)
            return false
        }
        if byteEdits.count == 1 {
            return offerSingle(edit, byteEdit: byteEdits[0], translator: translator, loaded: loaded)
        }
        return offerSeveral(edit, byteEdits: byteEdits, translator: translator)
    }

    // MARK: Marked text (D-e)

    /// Lets the storage take the marked text without telling the owner: the composition's
    /// first call replaces the selection, whose text is kept to put back on a cancel and
    /// whose range is what a commit replaces.
    private func beginComposition(over affectedRanges: [NSValue]) -> Bool {
        guard let storage = textView.textStorage, let units = affectedRanges.first?.rangeValue,
            NSMaxRange(units) <= storage.length
        else {
            NSSound.beep()
            return false
        }
        noteContentChange()
        composition = Composition(
            units: units, replacedText: storage.attributedSubstring(from: units),
            selection: textView.selectedRange(), storageLength: storage.length)
        return true
    }

    /// Commits what an input method has marked, as it stands, so an owner that is about to
    /// read the text or the selection finds no composition in the way.
    public func endComposition() {
        guard composition != nil else { return }
        composingView.unmarkText()
    }

    /// Forgets a composition without sending it: the owner is about to replace the whole
    /// text, so there is nothing to put back.
    private func abandonComposition() {
        guard composition != nil else { return }
        // Still set, so the storage edits AppKit makes to clear the marked text aren't typing.
        isAbandoningComposition = true
        textView.inputContext?.discardMarkedText()
        composingView.unmarkText()
        isAbandoningComposition = false
        composition = nil
    }

    /// Cancels a composition, sending nothing: the storage goes back to the text before it,
    /// the indexes' text, with the selection it had.
    private func revertComposition() {
        guard let started = composition, let storage = textView.textStorage else { return }
        isReplacingShownText = true
        abandonComposition()
        let markedLength = started.units.length + storage.length - started.storageLength
        let markedRange = NSRange(location: started.units.location, length: markedLength)
        if markedLength >= 0, NSMaxRange(markedRange) <= storage.length {
            storage.replaceCharacters(in: markedRange, with: started.replacedText)
            textView.setSelectedRange(started.selection)
        }
        isReplacingShownText = false
    }

    /// Every call that may have ended a composition lands here, as AppKit tells the delegate
    /// of none. The storage goes back to the text before the composition, and a commit is
    /// then typed over the range the composition started from: one ordinary edit, so it is
    /// translated, offered, mapped and given a final line ending as typing is, and a refusal
    /// leaves the storage as the composition found it. A cancel stops after the restore.
    private func finishCompositionIfEnded() {
        guard let started = composition, !isAbandoningComposition, !textView.hasMarkedText(),
            let storage = textView.textStorage
        else { return }
        composition = nil
        defer { scheduleSyntaxHighlighting() }
        let committedLength = started.units.length + storage.length - started.storageLength
        let committedRange = NSRange(location: started.units.location, length: committedLength)
        guard committedLength >= 0, NSMaxRange(committedRange) <= storage.length else {
            NSSound.beep()
            return
        }
        let committed = (storage.string as NSString).substring(with: committedRange)
        storage.replaceCharacters(in: committedRange, with: started.replacedText)
        textView.setSelectedRange(started.selection)
        let isCommit =
            committed != started.replacedText.string
            && (!committed.isEmpty || composingView.isInsertingText)
        guard isCommit else { return }
        textView.insertText(committed, replacementRange: started.units)
    }

    /// The edit with its parts in text order: AppKit's ranges aren't promised to be sorted.
    /// Nil when there are no parts, ranges and strings don't pair up, or parts overlap.
    private static func sortedEdit(_ ranges: [NSValue], _ strings: [String]) -> TextEdit? {
        guard !ranges.isEmpty, ranges.count == strings.count else { return nil }
        var parts: [TextReplacement] = []
        for (value, string) in zip(ranges, strings) {
            guard let range = Range(value.rangeValue) else { return nil }
            parts.append(TextReplacement(range, with: string))
        }
        // An insert sorts before a replacement starting at the same offset, which keeps them
        // from overlapping; `sorted` isn't stable, so equal parts are told apart by position.
        let order = parts.indices.sorted {
            let (first, second) = (parts[$0].range, parts[$1].range)
            return (first.lowerBound, first.upperBound, $0)
                < (second.lowerBound, second.upperBound, $1)
        }
        return TextEdit(order.map { parts[$0] })
    }

    private func offerSingle(
        _ edit: TextEdit, byteEdit: RangeReplacement, translator: TextEditTranslator,
        loaded: LoadedText
    ) -> Bool {
        let replacement = edit.replacements[0]
        let units = translator.characterRange(replacement.range, in: textView.string as NSString)
        let cursorAfter = byteEdit.range.lowerBound + UInt64(byteEdit.bytes.count)
        let finalLineEnding = finalLineEnding(appendedBy: replacement, loaded: loaded)
        var bytes = byteEdit.bytes
        if let finalLineEnding {
            guard
                let encodedEnding = try? TextEncoder.encode(
                    finalLineEnding, as: translator.encoding)
            else {
                // A line ending is ASCII, which every supported encoding holds.
                NSSound.beep()
                return false
            }
            bytes.append(encodedEnding)
        }
        let accepted =
            onEdit?(
                TextByteEdit(
                    range: byteEdit.range, bytes: bytes,
                    selectionBefore: fileBytes(of: textView.selectedRange(), in: loaded),
                    selectionAfter: cursorAfter..<cursorAfter)) ?? false
        guard accepted else { return false }
        acceptedEditCount += 1
        noteContentChange(invalidateSyntax: false)
        syntaxHighlighter?.shiftTokens(
            editedRange: NSRange(units),
            changeInLength: replacement.text.utf16.count - units.count)
        var lineEndingChange = LineEndingChange(of: edit, in: textView.string as NSString)
        if let finalLineEnding {
            lineEndingChange.include(LineEndingChange(adding: finalLineEnding))
        }
        editLoadedText { $0.lineEndings.apply(lineEndingChange) }
        updateLineStarts(replacing: units, with: replacement, translator: translator)
        pendingMapEdit = .single(
            units: units, replacement: replacement, translator: translator,
            finalLineEnding: finalLineEnding,
            decodeAgain: translator.unitsToDecodeAgain(
                afterReplacing: units, with: replacement, map: loaded.byteMap))
        return true
    }

    /// The file's line ending when `replacement` leaves the text without a final one (D-g):
    /// the dominant ending, LF in an empty file. The rule for typing,
    /// pasting and dropping; committed marked text calls it too (step 14f).
    func finalLineEnding(appendedBy replacement: TextReplacement, loaded: LoadedText) -> String? {
        let length = (textView.string as NSString).length
        guard !isReplacingMatch,
            TextEditTranslator.leavesNoFinalLineEnding(replacement, inTextOfLength: length)
        else { return nil }
        return Self.characters(of: loaded.lineEndings.dominant)
    }

    /// Both indexes update here, from the text before the edit; `textDidChange` only
    /// announces it.
    private func offerSeveral(
        _ edit: TextEdit, byteEdits: [RangeReplacement], translator: TextEditTranslator
    ) -> Bool {
        let first = byteEdits[0]
        let cursorAfter = first.range.lowerBound + UInt64(first.bytes.count)
        let accepted =
            onMultiEdit?(
                TextMultiByteEdit(
                    replacements: byteEdits, selectionBefore: first.range,
                    selectionAfter: cursorAfter..<cursorAfter)) ?? false
        guard accepted else { return false }
        acceptedEditCount += 1
        noteContentChange(invalidateSyntax: false)
        for part in edit.replacements.reversed() {
            syntaxHighlighter?.shiftTokens(
                editedRange: NSRange(part.range),
                changeInLength: part.text.utf16.count - part.range.count)
        }
        let characters = textView.string as NSString
        let lineEndingChange = LineEndingChange(of: edit, in: characters)
        lineNumberRuler?.releaseLineStarts()
        editLoadedText { loaded in
            loaded.lineEndings.apply(lineEndingChange)
            // `newText` is read only for a single replacement.
            translator.apply(
                edit, to: &loaded.byteMap, lineStarts: &loaded.lineStarts, oldText: characters,
                newText: characters)
        }
        lineNumberRuler?.lineStarts = loadedText?.lineStarts
        pendingMapEdit = .indexesUpdated
        return true
    }

    public func textDidChange(_ notification: Notification) {
        guard let pending = pendingMapEdit else { return }
        if case .single(
            let units, let replacement, let translator, let finalLineEnding, let decodeAgain) =
            pending
        {
            let characters = textView.string as NSString
            editLoadedText { loaded in
                translator.updateMap(
                    &loaded.byteMap, replacing: units, with: replacement, in: characters)
            }
            if let finalLineEnding {
                appendFinalLineEnding(finalLineEnding, translator: translator)
            }
            if let decodeAgain {
                let typed = units.lowerBound..<(units.lowerBound + replacement.text.utf16.count)
                decodeNeighbourhoodAgain(decodeAgain, around: typed)
            }
        }
        pendingMapEdit = nil
        fitWidthToLaidOutLines()
        scheduleSyntaxHighlighting()
        onShownTextChange?()
        onSelectionChange?()
    }

    /// Brings the text next to an edit to what a fresh decode of the file shows: the edit
    /// joined bytes that were placeholders into characters, or the reverse. `typed` is the
    /// new text's units and `neighbours` the units to take on each side. Runs once the
    /// storage and the indexes show the edit, and reads the owner's version of the same
    /// bytes, at most a few characters (so on the main actor); the owner is not told, as
    /// the edit it took is one step and this only catches the view up with its bytes. The
    /// carets keep their byte, which lands at the start of the character holding it.
    /// Without the bytes (none offered, unreadable, or past `cheapWindowByteCount`) the text
    /// stays as typed.
    private func decodeNeighbourhoodAgain(_ neighbours: NeighbourUnits, around typed: Range<Int>) {
        guard case .loaded(let loaded) = loadState, let storage = textView.textStorage,
            let source = currentBytes?()
        else { return }
        let characters = storage.mutableString
        let end = neighbours.after.map { typed.upperBound + $0 } ?? storage.length
        let units = (typed.lowerBound - neighbours.before)..<end
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        func fileByte(_ unit: Int) -> UInt64 {
            skip + UInt64(loaded.byteMap.byteOffset(forUnit: unit, in: characters))
        }
        let bytes = fileByte(units.lowerBound)..<fileByte(units.upperBound)
        // Reading can fail only if the file shrank under the session; the typed text then
        // stays and the next load shows the bytes.
        guard bytes.count <= TextTreeDiff.cheapWindowByteCount, bytes.upperBound <= source.length,
            let data = try? source.read(bytes), UInt64(data.count) == bytes.count
        else { return }
        neighbourhoodDecodeCount += 1
        let carets = textView.selectedRanges.map { fileBytes(of: $0.rangeValue, in: loaded) }
        _ = replaceShownText(
            of: bytes, with: TextDecoder.decode(data, as: loaded.detection.encoding)
        ) { _, _, _ in
            carets.map { caret in
                let start = self.unit(ofFileByte: caret.lowerBound)
                return NSRange(
                    location: start, length: self.unit(ofFileByte: caret.upperBound) - start)
            }
        }
    }

    private func unit(ofFileByte byte: UInt64) -> Int {
        guard let loaded = loadedText else { return 0 }
        return loaded.byteMap.unitOffset(
            forByte: Int(byte) - loaded.detection.byteOrderMarkLength,
            in: textView.string as NSString)
    }

    /// Puts the final line ending, already part of the byte edit the owner took, into the
    /// storage and the indexes, with the cursor where typing left it. A storage edit made
    /// here isn't offered to the delegate, so the owner doesn't hear of it twice and the
    /// rule doesn't run on it.
    private func appendFinalLineEnding(_ ending: String, translator: TextEditTranslator) {
        guard let storage = textView.textStorage else { return }
        let cursor = textView.selectedRange()
        let end = storage.length
        let replacement = TextReplacement(end..<end, with: ending)
        updateLineStarts(replacing: end..<end, with: replacement, translator: translator)
        storage.replaceCharacters(
            in: NSRange(location: end, length: 0),
            with: NSAttributedString(string: ending, attributes: textAttributes))
        let characters = textView.string as NSString
        editLoadedText { loaded in
            translator.updateMap(
                &loaded.byteMap, replacing: end..<end, with: replacement, in: characters)
        }
        textView.setSelectedRange(cursor)
    }

    // MARK: Replace (D-k)

    /// Whether the edit being made is a find-bar replacement, which never adds the final
    /// line ending typing does (D-g).
    private var isReplacingMatch = false
    /// How many edits the owner has taken, to tell whether a replacement went through.
    private var acceptedEditCount = 0

    /// Replaces `units` of the shown text with `text` as typing over a selection would: one
    /// undo step, encoded and offered to the owner, so a character the encoding can't hold
    /// is refused as typed text is. Unlike typing it never adds a final line ending. False
    /// when the view can't be edited, `units` isn't in the text, or the edit was refused.
    public func replace(units: Range<Int>, with text: String) -> Bool {
        guard canEdit, case .loaded = loadState,
            units.upperBound <= (textView.string as NSString).length
        else { return false }
        endComposition()
        let acceptedBefore = acceptedEditCount
        isReplacingMatch = true
        defer { isReplacingMatch = false }
        textView.insertText(text, replacementRange: NSRange(units))
        return acceptedEditCount > acceptedBefore
    }

    // MARK: Return (D-g, D-j)

    private static let lineBreakCommands = [
        #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
    ]

    /// Return inserts the file's line ending, as typed text, instead of AppKit's LF. The
    /// ending is the dominant one, counted when the file loaded and kept up to date by edits
    /// (D-j).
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

    private func noteContentChange(invalidateSyntax: Bool = true) {
        contentGeneration += 1
        if invalidateSyntax { syntaxHighlighter?.invalidate() }
        clearHighlights()
        onContentChange?()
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

    /// The text with the placeholders on their tinted background.
    private func attributedText(of decoded: DecodedText) -> NSAttributedString {
        let text = NSMutableAttributedString(string: decoded.text, attributes: textAttributes)
        for placeholder in decoded.placeholders {
            text.addAttribute(
                .backgroundColor, value: Self.placeholderBackground,
                range: NSRange(location: placeholder.unitOffset, length: 1))
        }
        return text
    }

    private func show(_ file: DecodedFile) {
        let step = StepTiming.start("show loaded text")
        defer { step?.end() }
        textView.textStorage?.setAttributedString(attributedText(of: file.text))
        // TextKit 2 on macOS 15/26 can retain stale viewport layout after a reload
        // following composition and undo, then loop in ensureLayoutForBounds.
        if let layout = textView.textLayoutManager {
            layout.invalidateLayout(for: layout.documentRange)
        }
        loadState = .loaded(file.loaded)
        updateEditability()
        lineNumberRuler?.lineStarts = file.loaded.lineStarts
        fitWidthToLaidOutLines()
        highlightShownText()
        onShownTextChange?()
    }

    private func showFailure(_ error: any Error) {
        textView.textStorage?.setAttributedString(NSAttributedString())
        loadState = .failed(error)
        updateEditability()
        lineNumberRuler?.lineStarts = nil
    }
}
