import AppKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

/// Action selectors of the hex editor, so menus and the command catalog can name them.
@objc public protocol HexEditorActions {
    @objc optional func undo(_ sender: Any?)
    @objc optional func redo(_ sender: Any?)
    @objc optional func editorSave(_ sender: Any?)
    @objc optional func editorRevertToSaved(_ sender: Any?)
    @objc optional func editorSaveAs(_ sender: Any?)
    /// Toggle the current byte position and cycle through the session's marks.
    @objc optional func toggleByteBookmark(_ sender: Any?)
    @objc optional func nextByteBookmark(_ sender: Any?)
    @objc optional func previousByteBookmark(_ sender: Any?)
    /// Populate the active editor's menu and jump to a represented offset.
    @objc optional func listByteBookmarks(_ sender: Any?)
    @objc optional func goToByteBookmark(_ sender: Any?)
    @objc optional func goToOffset(_ sender: Any?)
    @objc optional func copyAsHex(_ sender: Any?)
    @objc optional func copyAsText(_ sender: Any?)
    @objc optional func saveSelection(_ sender: Any?)
    @objc optional func insertFromFile(_ sender: Any?)
    @objc optional func editorFind(_ sender: Any?)
    @objc optional func editorFindNext(_ sender: Any?)
    @objc optional func editorFindPrevious(_ sender: Any?)
    @objc optional func editorFindAll(_ sender: Any?)
    @objc optional func editorUseSelectionForFind(_ sender: Any?)
    @objc optional func editorCloseFind(_ sender: Any?)
    @objc optional func editorShowReplace(_ sender: Any?)
    @objc optional func editorReplace(_ sender: Any?)
    @objc optional func editorReplaceAndFind(_ sender: Any?)
    @objc optional func editorReplaceAll(_ sender: Any?)
    @objc optional func toggleInsertMode(_ sender: Any?)
    @objc optional func showTextMode(_ sender: Any?)
    @objc optional func showHexMode(_ sender: Any?)
    @objc optional func toggleMarkdownPreview(_ sender: Any?)
    @objc optional func showMarkdownSource(_ sender: Any?)
    @objc optional func showMarkdownSplit(_ sender: Any?)
    @objc optional func showMarkdownPreview(_ sender: Any?)
    @objc optional func toggleWrapLines(_ sender: Any?)
    @objc optional func toggleFollow(_ sender: Any?)
    @objc optional func convertToUTF8(_ sender: Any?)
    /// Text › Encoding; the menu item's `representedObject` carries the encoding.
    @objc optional func readTextAsEncoding(_ sender: Any?)
    /// Text › Line Endings; the menu item's `representedObject` carries the ending.
    @objc optional func convertLineEndings(_ sender: Any?)
    @objc optional func toggleInspector(_ sender: Any?)
    @objc optional func toggleChecksum(_ sender: Any?)
    /// View options; the menu item's `representedObject` carries the value.
    @objc optional func setBytesPerRow(_ sender: Any?)
    @objc optional func setGrouping(_ sender: Any?)
    @objc optional func setOffsetBase(_ sender: Any?)
    @objc optional func setTextEncoding(_ sender: Any?)
    @objc optional func setByteOrder(_ sender: Any?)
}

@MainActor
final class HexEditorViewController: NSViewController, CommandScopeProviding, HexViewDelegate {
    weak var item: EditorItem?
    /// The raw target of a jump that the active surface rounded to a nearby caret.
    var roundedBookmark: (target: UInt64, caret: UInt64, mode: EditorMode, revision: UInt64)?
    let preferences: HexViewPreferences?
    let editorPreferences: EditorPreferences?
    let hexView = HexView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let streamProgressBar = StreamProgressBarView(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
    /// Nil until first used; see `findBar`.
    private(set) var builtFindBar: FindBarView?
    var isFindBarShown: Bool { builtFindBar?.isHidden == false }
    /// What the bar searches, kept while there is no bar to tell.
    var findSurface = FindBarView.Surface() {
        didSet { builtFindBar?.apply(findSurface) }
    }
    /// Nil until first used; see `inspector`.
    private(set) var builtInspector: InspectorView?
    /// The current calculation, if any.
    var checksumTask: Task<Void, Never>?
    var checksumSelection: (span: Range<UInt64>, revision: UInt64)?
    var isInspectorShown: Bool { builtInspector?.isHidden == false }
    let insertModeControl = NSSegmentedControl()
    let followButton = HeaderToggleButton.make(
        symbol: "arrow.down.to.line", label: "Follow")
    let modeControl = NSSegmentedControl(
        labels: ["Text", "Hex"], trackingMode: .selectOne, target: nil, action: nil)
    let markdownLayoutControl: NSSegmentedControl = {
        let control = NSSegmentedControl()
        let segments = HexEditorViewController.markdownLayoutSegments
        control.segmentCount = segments.count
        control.trackingMode = .selectOne
        for (index, segment) in segments.enumerated() {
            control.setImage(
                NSImage(systemSymbolName: segment.symbol, accessibilityDescription: segment.label),
                forSegment: index)
        }
        return control
    }()
    let encodingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let lineEndingPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Built when Text is first shown, cached until another view enters Text.
    var textController: TextModeViewController?
    /// Hosts `textController` beside `MarkdownPreviewView` for recognized Markdown files.
    var markdownController: MarkdownModeViewController?
    /// Built when a file past the editing limits is first shown, then kept likewise.
    var largeTextController: LargeTextViewController?
    /// Whether the inspector was open when Text hid it.
    var inspectorWasShown = false
    static let textSegment = 0
    static let hexSegment = 1
    /// The layout control's segments in order; a segment's index is its position here.
    static let markdownLayoutSegments: [(label: String, symbol: String, layout: MarkdownLayout)] = [
        ("Source", "text.alignleft", .source),
        ("Split", "rectangle.split.2x1", .split),
        ("Preview", "doc.richtext", .preview),
    ]
    private static let headerMetrics = WrappingRowLayout.Metrics(
        horizontalInset: 10, verticalInset: 6, spacing: 8, lineSpacing: 6)
    private static let separatorHeight: CGFloat = 1
    /// The height of the row's small controls.
    private static let headerControlHeight: CGFloat = 20
    private static let inspectorWidth: CGFloat = 280
    /// The most of a narrow editor the inspector takes, leaving the rest to the bytes.
    private static let inspectorWidthFraction: CGFloat = 0.6
    private let divider = NSBox()
    private let saveSelectionQueue = DispatchQueue(
        label: "TwinPanes.HexEditorViewController.saveSelection", qos: .userInitiated)
    private weak var headerDivider: NSView?
    private var theme = EditorSettings.default.theme
    /// The mode, encoding and other controls over the file.
    private(set) weak var headerRow: WrappingRowView?
    /// Switched by `applyVisibility()` as the stream progress bar, find bar, and inspector come and go.
    private var findBarBelowTop: NSLayoutConstraint?
    private var findBarBelowStreamBar: NSLayoutConstraint?
    private var hexBelowTop: NSLayoutConstraint?
    private var hexBelowStreamBar: NSLayoutConstraint?
    private var hexBelowFindBar: NSLayoutConstraint?
    private var hexToEdge: NSLayoutConstraint?
    private var hexToInspector: NSLayoutConstraint?

    // Streamed input state (HexEditorViewController+StreamInput.swift).
    var streamInputTask: Task<Void, Never>?
    var streamInputGeneration = 0
    /// Internal test seam called on the main actor when a streamed input finishes or cancels.
    var onStreamInputFinished: (@MainActor () -> Void)?

    // Find state (HexEditorViewController+Find.swift).
    /// Internal test seam so search tests can inject a deterministic `ByteReading`.
    var searchSourceOverride: (any ByteReading)?
    var searchSource: (any ByteReading)? { searchSourceOverride ?? item?.snapshot }
    var searchTask: Task<Void, Never>?
    var searchGeneration = 0
    /// Internal test seam called on the main actor when the active search finishes or cancels.
    var onSearchFinished: (@MainActor () -> Void)?
    /// The match the last find selected; "next" starts after it.
    var lastMatch: Range<UInt64>?
    /// The result of the last Find All, while its pattern is still the bar's pattern.
    var allMatches: (pattern: SearchPattern, result: Searcher.AllMatches)?
    /// The text mode's find state (HexEditorViewController+TextFind.swift).
    var textFind = TextFindState()
    /// Shown with the next find's result: Replace & Find's length warning.
    var findNote: String?
    /// True between `hexView(_:apply:)` and its matching `hexViewSelectionDidChange`.
    var applyingTypingEdit = false
    /// Re-applied in `viewDidLayout()` once the view is in a window with real bounds, so
    /// `.autoFit` and near-EOF scroll targets survive the initial 600x400 frame.
    var pendingScroll: PendingScroll?

    struct PendingScroll: Equatable {
        let topOffset: UInt64?
        let topRow: UInt64
    }
    /// Asks whether to revert the file named by the argument; a sheet unless a test
    /// replaces it.
    var confirmRevert: @MainActor (HexEditorViewController, String) async -> Bool =
        HexEditorViewController.askToRevert
    /// Asks what to do about the file changing on disk under unsaved edits; a sheet unless
    /// a test replaces it.
    var askAboutOutsideChange:
        @MainActor (HexEditorViewController, String) async -> OutsideChangeChoice =
            HexEditorViewController.askAboutOutsideChange

    enum OutsideChangeChoice { case keepMine, reload, saveAs }

    init(
        item: EditorItem, preferences: HexViewPreferences? = nil,
        editorPreferences: EditorPreferences? = nil
    ) {
        self.item = item
        self.preferences = preferences
        self.editorPreferences = editorPreferences
        super.init(nibName: nil, bundle: nil)
        hexView.isInsertMode = true
        if let preferences {
            hexView.options = preferences.options
            preferences.observe(self) { [weak self] options in
                guard let self else { return }
                self.hexView.options = options
                self.item?.updateStatus()
                self.viewIfLoaded?.window?.invalidateRestorableState()
            }
        }
        applyEditorSettings(editorPreferences?.settings ?? .default)
        editorPreferences?.observe(self) { [weak self] settings in
            self?.applyEditorSettings(settings)
        }
    }

    func applyCurrentAppearance() {
        applyEditorSettings(editorPreferences?.settings ?? .default)
    }

    func applyEditorSettings(_ settings: EditorSettings) {
        let font = EditorAppearance.font(for: settings, zoom: item?.zoom ?? .actualSize)
        let colors = EditorAppearance.colors(for: settings)
        theme = settings.theme
        headerRow?.metrics = Self.headerMetrics(for: theme)
        hexView.font = font
        hexView.colors = colors
        builtInspector?.colors = colors
        streamProgressBar.style = BarStyle(theme: settings.theme)
        textController?.applyAppearance(font: font, colors: colors)
        markdownController?.theme = settings.theme
        markdownController?.previewZoom = item?.markdownPreviewZoom ?? .actualSize
        largeTextController?.applyAppearance(font: font, colors: colors)
    }

    /// Under a theme that restyles the panes, a one-line row and its separator are as tall
    /// as a browser's column header, so the lines under them meet across the panels.
    private static func headerMetrics(for theme: AppTheme) -> WrappingRowLayout.Metrics {
        var metrics = headerMetrics
        guard theme.restylesPanes else { return metrics }
        let rowHeight = ColumnHeader.height - separatorHeight
        let spare = ((rowHeight - headerControlHeight) / 2).rounded(.down)
        metrics.verticalInset = min(metrics.verticalInset, max(0, spare))
        metrics.minimumLineHeight = rowHeight - 2 * metrics.verticalInset
        return metrics
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var commandScopes: [BindingScope] {
        item?.canUseMarkdownPreview == true
            ? [.item(.editor, part: "markdown"), .item(.editor)] : [.item(.editor)]
    }

    override func loadView() {
        let step = StepTiming.start("editor view")
        defer { step?.end() }
        hexView.delegate = self
        hexView.dataSource = item
        hexView.setAccessibilityIdentifier("hexView")
        // Both panels appear on demand: ⌘F for the find bar, ⌥⌘I for the inspector.
        streamProgressBar.isHidden = true
        streamProgressBar.onCancel = { [weak self] in self?.cancelStreamInput() }
        divider.boxType = .separator

        let root = NSView()
        insertModeControl.segmentCount = 2
        insertModeControl.setLabel("Insert", forSegment: 0)
        insertModeControl.setLabel("Overwrite", forSegment: 1)
        insertModeControl.trackingMode = .selectOne
        insertModeControl.controlSize = .small
        insertModeControl.target = self
        insertModeControl.action = #selector(selectInsertMode(_:))
        insertModeControl.setAccessibilityIdentifier("editorInsertMode")
        syncInsertMode()
        syncMode()
        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(selectMode(_:))
        modeControl.setAccessibilityIdentifier("editorMode")
        markdownLayoutControl.controlSize = .small
        markdownLayoutControl.target = self
        markdownLayoutControl.action = #selector(selectMarkdownLayout(_:))
        markdownLayoutControl.setAccessibilityIdentifier("editorMarkdownLayout")
        configureEncodingPopUp()
        configureLineEndingPopUp()
        followButton.toolTip = "Follow the end of the file"
        followButton.target = self
        followButton.action = #selector(toggleFollow(_:))
        followButton.setAccessibilityIdentifier("editorFollow")
        syncFollow()
        let header = WrappingRowView(
            [
                .init(modeControl), .init(encodingPopUp), .init(lineEndingPopUp),
                .init(insertModeControl), .init(followButton, isTrailing: true),
                .init(markdownLayoutControl, isTrailing: true),
            ], metrics: Self.headerMetrics(for: theme))
        headerRow = header
        header.translatesAutoresizingMaskIntoConstraints = false
        let headerDivider = NSBox()
        headerDivider.boxType = .separator
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)
        root.addSubview(headerDivider)
        self.headerDivider = headerDivider
        for child in [streamProgressBar, hexView] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        hexBelowTop = hexView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor)
        hexBelowStreamBar = hexView.topAnchor.constraint(equalTo: streamProgressBar.bottomAnchor)
        hexToEdge = hexView.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: header.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: Self.separatorHeight),
            streamProgressBar.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            streamProgressBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            streamProgressBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hexView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hexView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        applyVisibility()
    }

    /// The find bar, built and installed hidden on first use: its controls are most of
    /// what a new tab would otherwise lay out.
    var findBar: FindBarView {
        if let builtFindBar { return builtFindBar }
        loadViewIfNeeded()
        let bar = FindBarView(frame: NSRect(x: 0, y: 0, width: 600, height: 32))
        bar.isHidden = true
        bar.apply(findSurface)
        configure(bar)
        builtFindBar = bar
        install(bar)
        return bar
    }

    private func install(_ bar: FindBarView) {
        guard let headerDivider else { return }
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar, positioned: .below, relativeTo: hexView)
        findBarBelowTop = bar.topAnchor.constraint(equalTo: headerDivider.bottomAnchor)
        findBarBelowStreamBar = bar.topAnchor.constraint(equalTo: streamProgressBar.bottomAnchor)
        hexBelowFindBar = hexView.topAnchor.constraint(equalTo: bar.bottomAnchor)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        applyVisibility()
        joinKeyViewLoop()
    }

    /// The data inspector, built and installed hidden on first use, like the find bar.
    var inspector: InspectorView {
        if let builtInspector { return builtInspector }
        loadViewIfNeeded()
        let panel = InspectorView(
            frame: NSRect(x: 0, y: 0, width: Self.inspectorWidth, height: 400))
        panel.isHidden = true
        panel.checksumButton.target = self
        panel.checksumButton.action = #selector(toggleChecksum(_:))
        panel.colors = EditorAppearance.colors(for: editorPreferences?.settings ?? .default)
        builtInspector = panel
        install(panel)
        return panel
    }

    private func install(_ inspector: InspectorView) {
        for child in [divider, inspector] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        hexToInspector = hexView.trailingAnchor.constraint(equalTo: divider.leadingAnchor)
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: hexView.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            inspector.topAnchor.constraint(equalTo: hexView.topAnchor),
            inspector.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            inspector.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inspector.widthAnchor.constraint(
                lessThanOrEqualTo: view.widthAnchor, multiplier: Self.inspectorWidthFraction),
            preferredWidth(of: inspector),
        ])
        applyVisibility()
        joinKeyViewLoop()
    }

    /// No stronger than the split view's hold on a panel, so it never widens one.
    private func preferredWidth(of inspector: InspectorView) -> NSLayoutConstraint {
        let width = inspector.widthAnchor.constraint(equalToConstant: Self.inspectorWidth)
        width.priority = .defaultLow
        return width
    }

    /// AppKit built the window's key view loop without a panel that comes later, which
    /// would leave Tab stuck on it.
    func joinKeyViewLoop() {
        // The loop follows where the controls are, which a row learns when laid out.
        view.layoutSubtreeIfNeeded()
        view.window?.recalculateKeyViewLoop()
    }

    func syncInsertMode() {
        insertModeControl.isHidden = item?.mode.usesTextSurface == true
        insertModeControl.selectedSegment = hexView.isInsertMode ? 0 : 1
        headerRow?.reflow()
    }

    /// Puts the hex view below the stream progress bar / find bar and left of the inspector when they show.
    func applyVisibility() {
        divider.isHidden = !isInspectorShown
        let showStream = !streamProgressBar.isHidden
        let showFind = isFindBarShown
        let showInspector = isInspectorShown

        // Deactivate outgoing constraints before activating incoming ones to avoid transient conflicts.
        for constraint in [
            findBarBelowTop, findBarBelowStreamBar, hexBelowTop, hexBelowStreamBar,
            hexBelowFindBar, hexToEdge, hexToInspector,
        ] {
            constraint?.isActive = false
        }
        (showStream ? findBarBelowStreamBar : findBarBelowTop)?.isActive = true
        if showFind {
            hexBelowFindBar?.isActive = true
        } else if showStream {
            hexBelowStreamBar?.isActive = true
        } else {
            hexBelowTop?.isActive = true
        }
        (showInspector ? hexToInspector : hexToEdge)?.isActive = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let pending = pendingScroll,
            view.window != nil,
            hexView.bounds.width > 0,
            hexView.bounds.height > 0
        else { return }
        pendingScroll = nil
        guard let item, item.length > 0 else { return }
        let targetRow =
            pending.topOffset.map { $0 / UInt64(max(hexView.layout.bytesPerRow, 1)) }
            ?? pending.topRow
        hexView.scroll(toTopRow: targetRow)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        item?.updateStatus()
        updateInspector()
    }

    override func cancelOperation(_ sender: Any?) {
        if isStreamingInput {
            cancelStreamInput()
        } else {
            nextResponder?.doCommand(by: #selector(cancelOperation(_:)))
        }
    }

    // MARK: HexViewDelegate

    func hexViewSelectionDidChange(_ view: HexView) {
        roundedBookmark = nil
        if applyingTypingEdit {
            applyingTypingEdit = false
        } else {
            item?.breakTypingBurst()
        }
        item?.updateStatus()
        updateInspector()
        view.window?.invalidateRestorableState()
    }

    func hexViewDidScroll(_ view: HexView) {
        pendingScroll = nil
    }

    func hexViewDidChangeColumn(_ view: HexView) {
        item?.breakTypingBurst()
    }

    func hexViewDidLoadBytes(_ view: HexView) {
        updateInspector()
    }

    func hexViewWillBeginEdit(_ view: HexView) -> Bool { item?.prepareForEdit() ?? false }

    /// Shows the bytes at the cursor; waits for the page if it isn't cached yet without
    /// cancelling the hex view's own viewport prefetch.
    func updateInspector() {
        updateChecksumSelection()
        guard let inspector = builtInspector, !inspector.isHidden, let item else { return }
        let cursor = hexView.selection.cursor
        let range = cursor..<min(item.length, cursor + UInt64(Inspector.byteCount))
        if let bytes = item.cachedBytes(range) { return inspector.show(bytes) }
        item.snapshot.prefetch(range, supersede: false) { [weak self] _ in
            guard let self, let item = self.item, self.hexView.selection.cursor == cursor else {
                return
            }
            inspector.show(item.cachedBytes(range) ?? Data())
        }
    }

    @objc func toggleInspector(_ sender: Any?) {
        inspector.isHidden.toggle()
        applyVisibility()
        updateInspector()
    }

    func hexView(_ view: HexView, didFailToRead error: Error) {
        item?.host?.showStatus("\(error)")
    }

    func hexView(_ view: HexView, selectionTooLargeToCopy range: Range<UInt64>) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "The selection is too large to copy"
        alert.informativeText =
            "\(range.count.formatted()) bytes selected; copying is limited to "
            + "\(HexCopy.maxBytes.formatted()) bytes. Save the selection to a file instead?"
        alert.addButton(withTitle: "Save Selection…")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.saveSelection(nil) }
        }
    }

    // MARK: Commands

    /// Go to Offset in hex, Go to Line in text: one command, one prompt.
    @objc func goToOffset(_ sender: Any?) {
        if item?.mode.usesTextSurface == true {
            presentGoToPrompt(
                title: "Go to Line",
                help: "A line (42) or a line and column (42:7), counting from 1. "
                    + "A line past the end goes to the last line.",
                placeholder: "1"
            ) { [weak self] typed in self?.item?.goToLine(typing: typed) }
        } else {
            presentGoToPrompt(
                title: "Go to Offset",
                help:
                    "Decimal (4096), hex (0x1000, 1000h, $1000), or relative to the cursor (+0x10, -64).",
                placeholder: "0x0"
            ) { [weak self] typed in self?.goToOffset(typing: typed) }
        }
    }

    private func goToOffset(typing text: String) {
        guard let item else { return }
        if let offset = item.offset(for: text, cursor: hexView.selection.cursor) {
            hexView.go(to: offset)
        } else {
            NSSound.beep()
            item.host?.showStatus("“\(text)” isn't an offset in this file")
        }
    }

    /// Asks for one line of text in a sheet and passes it to `go` when the user presses Go.
    private func presentGoToPrompt(
        title: String, help: String, placeholder: String,
        go: @escaping (String) -> Void
    ) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = help
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { go(field.stringValue) }
        }
    }

    @objc func copyAsHex(_ sender: Any?) { hexView.copySelection(as: .hex) }

    @objc func copyAsText(_ sender: Any?) {
        hexView.copySelection(as: .text(hexView.options.textEncoding))
    }

    @objc func saveSelection(_ sender: Any?) {
        guard let item, let window = view.window else { return }
        let range = hexView.selection.range
        guard !range.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue =
            item.url.deletingPathExtension().lastPathComponent
            + "-\(range.lowerBound)-\(range.count).bin"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, let item = self.item, response == .OK, let destination = panel.url
            else { return }
            self.writeSelection(range, of: item, to: destination)
        }
    }

    func writeSelection(
        _ range: Range<UInt64>, of item: EditorItem, to destination: URL,
        completion: (@MainActor () -> Void)? = nil
    ) {
        item.host?.showStatus("Saving \(range.count.formatted()) bytes…")
        let source = item.snapshot
        let scope = item.scope
        saveSelectionQueue.async {
            let error = withExtendedLifetime(scope) {
                Self.write(source, range: range, to: destination)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    self?.item?.host?.showStatus(
                        error.map {
                            "Saving failed: \(($0 as? ByteSourceError)?.description ?? $0.localizedDescription)"
                        }
                            ?? "Saved \(range.count.formatted()) bytes to \(destination.lastPathComponent)"
                    )
                    completion?()
                }
            }
        }
    }

    /// Saves `range` of `source` to `destination`; removes any partial output on failure
    /// and returns the error, if any.
    nonisolated static func write(
        _ source: some ByteReading, range: Range<UInt64>, to destination: URL
    )
        -> Error?
    {
        do {
            try source.write(range, to: destination)
            return nil
        } catch {
            try? FileManager.default.removeItem(at: destination)
            return error
        }
    }
}
