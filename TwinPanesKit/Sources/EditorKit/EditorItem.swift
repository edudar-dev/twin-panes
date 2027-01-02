import AppKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

extension ItemKind {
    /// Editor items, in any mode. Bindings in `.item(.editor)` apply to all of them.
    public static let editor: ItemKind = "editor"
}

/// A hex editor tab over one file's `EditorSession` (D30, D69, docs/spec/editors.md#editor-item-and-mode-routing). The session
/// owns the bytes, the undo history and the saved version; the tab keeps presentation
/// (selection, typing burst, find, view options) and follows the session's changes.
/// Every read the view, search, inspector and Save Selection make goes through the
/// session's current snapshot.
@MainActor
public final class EditorItem: WorkspaceItem {
    private static let asyncCopyThreshold = 256 * 1024
    private let copyQueue = DispatchQueue(
        label: "TwinPanes.EditorItem.copy", qos: .userInitiated)

    public let id = ItemID()
    public let kind: ItemKind = .editor
    public let preferredSlot: SlotID = .leftPanel
    public let session: EditorSession
    public weak var host: WorkspaceHost?
    public var onChange: (() -> Void)?
    /// Called after Save As moved the session to another file (the app notes it as a
    /// recent file).
    public var didSaveAs: ((URL) -> Void)?
    /// Decides whether this view should present an external-change sheet when several
    /// views share one session (the app prefers the view in the key window).
    public var shouldPresentOutsideChange: (@MainActor () -> Bool)?
    /// Last URL observed on `session`, so Save As from another view updates this view's
    /// Markdown location and highlighting.
    var lastObservedURL: URL
    /// Injected Markdown folder-grant and relative-link callbacks (the app supplies these
    /// using `FolderGrants` and `MainFrameLayout` without `EditorKit` importing `BrowserKit`).
    public var markdownFolderGrantScope: (@MainActor (URL) -> SecurityScope?)?
    public var hasMarkdownFolderGrant: (@MainActor (URL) -> Bool)?
    public var requestMarkdownFolderGrant: (@MainActor (EditorItem, URL) -> Void)?
    public var openMarkdownRelativeLink: (@MainActor (EditorItem, String) -> Void)?

    /// The app's spare preview web view, so this tab's first preview opens without a wait.
    public var markdownWebViewSpare: MarkdownWebViewSpare?

    public var url: URL { session.url }
    public var source: ByteSource { session.buffer.original }
    /// The edit model over `source`.
    public var buffer: EditBuffer { session.buffer }
    /// Keeps sandbox access while the session lives (docs/spec/sandbox.md#security-scope-lifetimes).
    var scope: SecurityScope? { session.scope }
    /// Views of one session share it, so the close workflow asks once per session.
    public var sessionKey: AnyHashable? { session.id }

    /// The last typed byte, for coalescing a typing burst into one undo step.
    var lastTyping: Typing?
    struct Typing {
        let kind: HexEditRequest.Kind
        let column: HexLayout.Column
        let cursorAfter: UInt64
        let time: ContinuousClock.Instant
    }

    /// The mode the tab shows; changed by `setMode(_:)` (EditorItem+Mode.swift).
    public internal(set) var mode = EditorMode.hex
    /// Layout when showing a recognized Markdown file in Text mode (`Source | Split | Preview`).
    public internal(set) var markdownLayout: MarkdownLayout = .source
    /// Split ratio for Markdown Split layout (`0.15...0.85`, default `0.5`).
    public internal(set) var markdownSplitFraction: Double =
        MarkdownModeViewController.defaultSplitFraction
    var pendingMarkdownLayout: MarkdownLayout?
    /// Why the large-text viewer shows the text; nil while the editable view does.
    var viewerReason: LargeTextReadOnlyReason?
    var isTextPreflight = false
    /// The version the large-text viewer reads; nil while it reads none.
    var viewerText: ShownText?
    /// The editable view, unless the large-text viewer has taken its place: what it holds
    /// then is not what is shown, so no command may act on it.
    var textEditor: TextModeViewController? {
        viewerReason == nil && !isTextPreflight ? controller.textController : nil
    }
    /// `contentRevision` of the version the text view shows, nil before the first load.
    var textRevision: UInt64?
    /// The version the text view shows, which the next session change is compared with.
    var shownText: ShownText?
    /// How many times another app wrote into the file while the session read it live.
    var outsideRewrites = 0
    /// The encodings of versions a conversion made or replaced (`noteConversion`).
    var recordedEncodings = RecordedEncodings()
    /// The encoding picked in Text › Encoding for this tab; nil reads by detection.
    var encodingOverride: TextEncoding?
    /// The rewrite of the whole text under way (`convertToUTF8()`, `convertLineEndings(to:)`),
    /// nil when none runs.
    var textRewrite: Task<Void, Never>? {
        didSet { updateTextEditability() }
    }
    /// The bytes to select in the text view once it has loaded (hex to text switching).
    var pendingTextSelection: Range<UInt64>?
    /// A restored place waits for the line-length scan to choose a text surface.
    var pendingViewerPlace: LargeTextPlace?
    var textLoad: Task<Void, Never>?
    /// The task bringing the text view up to date with the session, nil when none runs.
    var textSync: Task<Void, Never>? {
        didSet { updateTextEditability() }
    }
    /// The load `openInDefaultMode()` started, which may then show the text.
    var defaultModeLoad: Task<Void, Never>?
    /// True while the text view's own edit is being written into the session, so the
    /// session's notification doesn't reload the text the view already shows.
    var applyingTextEdit = false
    /// How many times `setMode(_:)` changed the mode, to tell a user's switch from none.
    var modeSwitchCount = 0

    let preferences: HexViewPreferences?
    let editorPreferences: EditorPreferences?
    let largeTextIndexer: BackgroundLineIndexer?
    lazy var controller = StepTiming.measure("build editor controller") {
        HexEditorViewController(
            item: self, preferences: preferences, editorPreferences: editorPreferences)
    }

    var editableTextByteLimit: UInt64 {
        editorPreferences?.settings.editableTextByteLimit ?? TextModeLimits.fileByteCount
    }
    /// Editable-text byte limit captured on entering Text mode so lowering the preference
    /// never ejects an already-open editable tab on Undo/Redo or session sync, and raising
    /// it never rewrites an already-open read-only banner to contradict the file's size.
    var activeEditableTextByteLimit: UInt64 = TextModeLimits.fileByteCount

    /// Opens `url` in a new session. Throws `ByteSourceError` for anything but a readable
    /// regular file.
    public convenience init(
        url: URL, scope: SecurityScope? = nil, preferences: HexViewPreferences? = nil,
        editorPreferences: EditorPreferences? = nil
    ) throws {
        self.init(
            session: try EditorSession(url: url, scope: scope), preferences: preferences,
            editorPreferences: editorPreferences)
    }

    /// A tab showing `session`, optionally syncing display options and supplying its indexer.
    /// An indexer belongs to one tab: starting another run on it cancels the first.
    public init(
        session: EditorSession, preferences: HexViewPreferences? = nil,
        editorPreferences: EditorPreferences? = nil,
        largeTextIndexer: BackgroundLineIndexer? = nil
    ) {
        self.session = session
        self.lastObservedURL = session.url
        self.preferences = preferences
        self.editorPreferences = editorPreferences
        self.largeTextIndexer = largeTextIndexer
        session.attachView(self)
        session.observe(self) { [weak self] change in self?.sessionChanged(change) }
    }

    public internal(set) var contentRevision: UInt64 = 0
    /// The current version, for reading on any thread.
    public var snapshot: EditSnapshot { buffer.snapshot() }

    public var title: String { url.lastPathComponent }
    public var paneFile: URL? { url }
    public var icon: NSImage? {
        StepTiming.measure("editor icon") { NSWorkspace.shared.icon(forFile: url.path) }
    }
    public var viewController: NSViewController { controller }
    public var preferredFirstResponder: NSView? {
        guard mode.usesTextSurface else { return controller.hexView }
        if isMarkdownPreviewOnly { return controller.markdownController?.preferredFocusView }
        return largeText?.textSurface ?? textEditor?.textView
    }
    public var hexView: HexView { controller.hexView }
    /// How many matches the text mode's Find All highlights.
    public var textHighlightCount: Int { controller.textController?.highlightedUnits.count ?? 0 }

    /// Per-tab presentation mode; true permits insertion at the end position.
    public var isInsertMode: Bool {
        get { hexView.isInsertMode }
        set { hexView.isInsertMode = newValue }
    }

    /// Whether the text view wraps lines (Text > Wrap Lines, D-g); per tab.
    public var wrapsLines = true {
        didSet {
            controller.textController?.setWrapsLines(wrapsLines)
            controller.view.window?.invalidateRestorableState()
        }
    }

    /// Wrapping in the read-only viewer starts off independently of editable Text.
    var wrapsLargeTextLines = false {
        didSet {
            controller.largeTextController?.wrapsLines = wrapsLargeTextLines
            controller.view.window?.invalidateRestorableState()
        }
    }

    /// Per-tab zoom for editable Text, Large-Text, and Hex surfaces (restored in `EditorState`).
    public var zoom: ViewerZoom = .actualSize {
        didSet {
            guard zoom != oldValue else { return }
            controller.applyCurrentAppearance()
            controller.viewIfLoaded?.window?.invalidateRestorableState()
        }
    }

    /// Per-tab zoom for Markdown Preview (`WKWebView.pageZoom`), independent from Source in Split layout.
    public var markdownPreviewZoom: ViewerZoom = .actualSize {
        didSet {
            guard markdownPreviewZoom != oldValue else { return }
            controller.markdownController?.previewZoom = markdownPreviewZoom
            controller.viewIfLoaded?.window?.invalidateRestorableState()
        }
    }

    /// Status line text for the current cursor and selection.
    public var statusText: String {
        guard length > 0 else {
            let saving =
                session.isSaving ? " · " + Self.savingStatus(progress: session.saveProgress) : ""
            return "\(title) · empty file" + saving
        }
        var parts = mode.usesTextSurface ? textStatusParts : hexStatusParts
        parts.append("Size \(Self.byteCount(length))")
        if let reason = markdownUnavailableReason, isMarkdownType { parts.append(reason) }
        parts += fileStateParts
        return parts.joined(separator: " · ")
    }

    private var hexStatusParts: [String] {
        let cursor = hexView.selection.cursor
        let range = hexView.selection.range
        var parts = ["Offset \(Self.hex(cursor)) (\(cursor))"]
        // Offsets and selection stay in file order, so say when the digits don't.
        if hexView.options.reversesGroups { parts.append("Little-endian groups") }
        if range.count > 1 {
            let last = Self.hex(range.upperBound - 1)
            parts.append("Selected \(range.count) bytes (\(Self.hex(range.lowerBound))…\(last))")
        }
        return parts
    }

    private var textStatusParts: [String] {
        if let largeText { return Self.statusParts(of: largeText.status) }
        guard let text = textEditor else { return [] }
        var status = TextStatus(selection: .empty, encoding: nil, lineEndings: nil)
        let characters = text.textView.string as NSString
        let selectedRange = text.textView.selectedRange
        if !isMarkdownPreviewOnly {
            status.selection = TextStatus.selection(in: characters, range: selectedRange)
        }
        if case .loaded(let loaded) = text.loadState {
            if !isMarkdownPreviewOnly {
                status.position = TextStatus.position(
                    ofCaret: selectedRange.location, in: characters, lineStarts: loaded.lineStarts)
            }
            status.encoding = loaded.detection.encoding
            status.lineEndings = loaded.lineEndings
        }
        return status.parts
    }

    private var fileStateParts: [String] {
        var parts: [String] = []
        if session.isSaving {
            parts.append(Self.savingStatus(progress: session.saveProgress))
        } else if case .readOnly(let reason) = session.access {
            parts.append("Read-only: \(reason)")
        } else if isDirty {
            parts.append(session.wasRecovered ? "Recovered unsaved changes" : "Modified")
        }
        if session.isNarrowed { parts.append("No crash recovery on this volume") }
        if isFollowing && mode.usesTextSurface { parts.append("Following") }
        switch session.fileState {
        case .unchanged: break
        case .changed: parts.append("Changed on disk")
        case .deleted: parts.append("Deleted on disk")
        }
        return parts
    }

    /// Formats the core's normalized save fraction; nil means progress is pending.
    static func savingStatus(progress: Double?) -> String {
        guard let progress else { return "Saving…" }
        let percentScale = 100.0
        return "Saving… \(Int((progress * percentScale).rounded()))%"
    }

    /// The offset Go to Offset means by `text` (decimal, hex or relative to `cursor`,
    /// see `HexOffsetParser`), or nil if it isn't one or lies outside the file.
    func offset(for text: String, cursor: UInt64) -> UInt64? {
        guard let offset = HexOffsetParser.parse(text, current: cursor),
            offset < max(length, 1)
        else { return nil }
        return offset
    }

    func updateStatus() {
        let step = StepTiming.start("editor status")
        defer { step?.end() }
        controller.syncInsertMode()
        controller.syncMarkdownAvailability()
        controller.syncEncodingPopUp()
        controller.syncLineEndingPopUp()
        controller.syncFollow()
        host?.showStatus(statusText)
    }

    /// Stops a running search or streamed input, which would otherwise keep scanning (and
    /// keep the file open) after the tab is gone. Stops watching and closes the session
    /// only when this was its last attached view (docs/spec/storage.md#sessions-registry-and-first-edit-protection).
    public func willClose() {
        controller.cancelSearch()
        controller.checksumTask?.cancel()
        controller.cancelStreamInput()
        controller.textController?.setSyntaxHighlightMode(nil)
        controller.markdownController?.tearDownPreview()
        textRewrite?.cancel()
        textSync?.cancel()
        stopViewer()
        session.unobserve(self)
        let lastView = session.detachView(self)
        refreshOtherTextControls()
        if lastView {
            session.stopWatching()
            session.close()
        }
    }

    static func hex(_ value: UInt64) -> String {
        "0x" + String(value, radix: 16, uppercase: true)
    }

    static func byteCount(_ value: UInt64) -> String {
        let exact = "\(value.formatted()) bytes"
        guard value >= 1_000 else { return exact }
        let short = ByteCountFormatter.string(
            fromByteCount: Int64(clamping: value), countStyle: .file)
        return "\(short) (\(exact))"
    }
}

extension EditorItem: HexViewDataSource {
    public var length: UInt64 { buffer.length }

    public func cachedBytes(_ range: Range<UInt64>) -> Data? { snapshot.cachedBytes(range) }

    public func prefetch(
        _ range: Range<UInt64>, completion: @escaping @MainActor (Error?) -> Void
    ) {
        snapshot.prefetch(range) { error in completion(error) }
    }

    public func read(_ range: Range<UInt64>) throws -> Data { try snapshot.read(range) }

    public func modifiedRanges(in range: Range<UInt64>) -> [Range<UInt64>] {
        snapshot.modifiedRanges(in: range)
    }

    /// Copies through `readSequential` so copying up to 16 MiB never evicts the view's
    /// LRU page cache; large selections read off the main thread while keeping `scope`.
    public func readForCopy(
        _ range: Range<UInt64>, completion: @escaping @MainActor (Result<Data, Error>) -> Void
    ) {
        let readExact: @Sendable (EditSnapshot) -> Result<Data, Error> = { source in
            Result {
                let data = try source.readSequential(range)
                guard UInt64(data.count) == range.count else {
                    throw ByteSourceError.truncated(
                        expected: range.upperBound, available: range.lowerBound + UInt64(data.count)
                    )
                }
                return data
            }
        }
        let source = snapshot
        if range.count <= Self.asyncCopyThreshold {
            completion(readExact(source))
            return
        }
        let scope = self.scope
        copyQueue.async {
            let result = withExtendedLifetime(scope) { readExact(source) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}
