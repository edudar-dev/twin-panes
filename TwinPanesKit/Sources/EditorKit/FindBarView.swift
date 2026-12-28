import AppKit
import TwinPanesCore
import WorkspaceKit

/// The inline find bar at the top of an editor item (docs/spec/editors.md#in-file-find-and-replace): a pattern field,
/// what kind of pattern it is, previous/next, Find All, and progress for long searches,
/// with a replace row below on demand (docs/spec/editors.md#in-file-find-and-replace). It only collects input
/// and shows state; `HexEditorViewController` runs the search and the replacing.
@MainActor
final class FindBarView: NSView, CommandScopeProviding, NSSearchFieldDelegate {
    enum Kind: Int, CaseIterable {
        case hex, utf8, utf16LE, utf16BE

        var title: String {
            switch self {
            case .hex: return "Hex"
            case .utf8: return "Text (UTF-8)"
            case .utf16LE: return "Text (UTF-16 LE)"
            case .utf16BE: return "Text (UTF-16 BE)"
            }
        }
    }

    /// Which of the editor's surfaces the bar searches; it decides the options it offers.
    struct Surface: Hashable {
        var isText = false
        var isLargeText = false
        var isMarkdownPreview = false
    }

    /// What a text-mode search looks for: the field's text and the options.
    struct TextQuery: Equatable {
        let pattern: String
        let options: TextSearch.Options
    }

    var onFind: ((Searcher.Direction) -> Void)?
    var onFindAll: (() -> Void)?
    var onPatternChange: (() -> Void)?
    var onDone: (() -> Void)?
    var onReplace: (() -> Void)?
    var onReplaceAndFind: (() -> Void)?
    var onReplaceAll: (() -> Void)?

    let field = NSSearchField()
    let kindPopUp = NSPopUpButton()
    /// The search options available on the current surface.
    let options = NSSegmentedControl()
    private enum Option: Int, CaseIterable {
        case ignoreCase, wholeWord, regularExpression

        var title: String {
            switch self {
            case .ignoreCase: "Ignore Case"
            case .wholeWord: "Whole Word"
            case .regularExpression: "Regular Expression"
            }
        }

        var glyph: String {
            switch self {
            case .ignoreCase: "Aa"
            case .wholeWord: "ab"
            case .regularExpression: ".*"
            }
        }

        func image() -> NSImage {
            let size = NSSize(width: 20, height: 18)
            let bracketHeight: CGFloat = 3
            let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            let label = NSAttributedString(string: glyph, attributes: [.font: font])
            let image = NSImage(size: size, flipped: false) { rect in
                let x = (rect.width - label.size().width) / 2
                label.draw(at: NSPoint(x: x, y: bracketHeight))
                if self == .wholeWord {
                    let bracket = NSBezierPath()
                    let bottom: CGFloat = 0.5
                    let right = x + label.size().width
                    bracket.move(to: NSPoint(x: x, y: bracketHeight))
                    bracket.line(to: NSPoint(x: x, y: bottom))
                    bracket.line(to: NSPoint(x: right, y: bottom))
                    bracket.line(to: NSPoint(x: right, y: bracketHeight))
                    NSColor.black.setStroke()
                    bracket.stroke()
                }
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = title
            return image
        }
    }

    private let steps = NSSegmentedControl()
    let findAll = NSButton(title: "Find All", target: nil, action: nil)
    private let status = FindStatusView()
    var statusLabel: NSTextField { status.label }
    private let done = NSButton()
    let replaceField = NSSearchField()
    private let replace = NSButton(title: "Replace", target: nil, action: nil)
    private let replaceAndFind = NSButton(title: "Replace & Find", target: nil, action: nil)
    private let replaceAll = NSButton(title: "Replace All", target: nil, action: nil)
    private var replaceRow: [NSControl] { [replaceField, replace, replaceAndFind, replaceAll] }
    private var rows: WrappingRowView?
    private var hexIgnoresCase = false
    private var savedTextOptions = TextSearch.Options()
    /// One line of small controls is 32 points tall, and two are 64.
    private static let metrics = WrappingRowLayout.Metrics(
        horizontalInset: 8, verticalInset: 5, spacing: 8, lineSpacing: 10, minimumLineHeight: 22)
    private static let fieldWidth: CGFloat = 200
    /// Room for "Searching…" and the progress bar; longer statuses truncate.
    private static let statusWidth: CGFloat = 160

    var commandScopes: [BindingScope] { [.item(.editor, part: "findBar")] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.placeholderString = "Find"
        field.sendsWholeSearchString = true
        field.sendsSearchStringImmediately = false
        field.target = self
        field.action = #selector(fieldEntered(_:))
        field.delegate = self
        field.setAccessibilityIdentifier("findField")

        for kind in Kind.allCases { kindPopUp.addItem(withTitle: kind.title) }
        kindPopUp.selectItem(at: Kind.utf8.rawValue)
        kindPopUp.target = self
        kindPopUp.action = #selector(optionsChanged(_:))
        options.trackingMode = .selectAny
        options.target = self
        options.action = #selector(optionsChanged(_:))
        options.setAccessibilityIdentifier("findOptions")
        updateOptionVisibility()

        steps.segmentCount = 2
        steps.trackingMode = .momentary
        steps.setImage(
            NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous"),
            forSegment: 0)
        steps.setImage(
            NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next"),
            forSegment: 1)
        steps.setToolTip("Find Previous", forSegment: 0)
        steps.setToolTip("Find Next", forSegment: 1)
        steps.target = self
        steps.action = #selector(stepClicked(_:))
        findAll.target = self
        findAll.action = #selector(findAllClicked(_:))
        done.image = NSImage(
            systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close Find Bar")
        done.imagePosition = .imageOnly
        done.isBordered = false
        done.toolTip = "Close Find Bar"
        done.setAccessibilityIdentifier("closeFindBar")
        done.target = self
        done.action = #selector(doneClicked(_:))
        replace.target = self
        replace.action = #selector(replaceClicked(_:))
        replaceAndFind.target = self
        replaceAndFind.action = #selector(replaceAndFindClicked(_:))
        replaceAll.target = self
        replaceAll.action = #selector(replaceAllClicked(_:))
        replaceField.placeholderString = "Replace"
        replaceField.searchMenuTemplate = nil
        replaceField.setAccessibilityIdentifier("replaceField")

        statusLabel.setAccessibilityIdentifier("findStatus")

        let controls: [NSControl] = [
            kindPopUp, options, steps, findAll, done, replaceField,
            replace, replaceAndFind,
            replaceAll,
        ]
        for control in controls {
            control.controlSize = .small
            control.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        field.controlSize = .small
        // AppKit restores the magnifier when the control size changes.
        setReplaceIcon()

        // The replace row lines up under the find field while there is room.
        for control in replaceRow { control.isHidden = true }
        let rows = WrappingRowView(
            [
                .init(kindPopUp), .init(field, width: Self.fieldWidth, fills: true),
                .init(options), .init(steps),
                .init(findAll), .init(status, width: Self.statusWidth, fills: true),
                .init(done, isTrailing: true),
                .init(
                    replaceField, width: Self.fieldWidth, fills: true, startsRow: true,
                    alignsWith: field),
                .init(replace), .init(replaceAndFind), .init(replaceAll),
            ], metrics: Self.metrics)
        self.rows = rows
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.topAnchor.constraint(equalTo: topAnchor),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        optionsChanged(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Fit the wider symbol into the magnifier's space so it clears the text.
    private func setReplaceIcon() {
        guard let cell = replaceField.cell as? NSSearchFieldCell,
            let button = cell.searchButtonCell, let size = button.image?.size,
            let symbol = NSImage(
                systemSymbolName: "arrow.2.squarepath", accessibilityDescription: "Replace")
        else { return }
        let height = size.width * symbol.size.height / symbol.size.width
        let icon = NSImage(size: size, flipped: false) { bounds in
            let rect = NSRect(
                x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
            symbol.draw(in: rect)
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = symbol.accessibilityDescription
        button.image = icon
    }

    func apply(_ surface: Surface) {
        isTextMode = surface.isText
        isLargeTextMode = surface.isLargeText
        isMarkdownPreviewMode = surface.isMarkdownPreview
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    var kind: Kind {
        get { Kind(rawValue: kindPopUp.indexOfSelectedItem) ?? .utf8 }
        set {
            kindPopUp.selectItem(at: newValue.rawValue)
            optionsChanged(nil)
        }
    }

    /// Text mode searches the shown text: the kind pop-up gives way to Whole Word and
    /// Regular Expression, and each mode keeps its own options (docs/spec/editors.md#in-file-find-and-replace).
    var isTextMode = false {
        didSet {
            guard isTextMode != oldValue else { return }
            if isTextMode {
                hexIgnoresCase = ignoresCase
                textOptions = savedTextOptions
            } else {
                savedTextOptions = textOptions
                ignoresCase = hexIgnoresCase
            }
            updateOptionVisibility()
            optionsChanged(nil)
        }
    }

    var isLargeTextMode = false {
        didSet {
            updateOptionVisibility()
            if isLargeTextMode { showsReplace = false }
        }
    }

    /// Markdown Preview-only layout searches the rendered WebKit page: Whole Word, Regular
    /// Expression, Find All, and Replace are hidden.
    var isMarkdownPreviewMode = false {
        didSet {
            updateOptionVisibility()
            if isMarkdownPreviewMode { showsReplace = false }
        }
    }

    private func updateOptionVisibility() {
        kindPopUp.isHidden = isTextMode
        let count =
            isTextMode && !isLargeTextMode && !isMarkdownPreviewMode
            ? Option.allCases.count : 1
        if count != options.segmentCount {
            // AppKit discards the selections of removed segments.
            let current = isTextMode ? textOptions : savedTextOptions
            options.segmentCount = count
            for option in Option.allCases.prefix(count) {
                options.setImage(option.image(), forSegment: option.rawValue)
                options.setToolTip(option.title, forSegment: option.rawValue)
            }
            if isTextMode {
                textOptions = current
            } else {
                ignoresCase = hexIgnoresCase
            }
            options.invalidateIntrinsicContentSize()
        }
        findAll.isHidden = isMarkdownPreviewMode
        rows?.reflow()
    }

    var ignoresCase: Bool {
        get { options.isSelected(forSegment: Option.ignoreCase.rawValue) }
        set { options.setSelected(newValue, forSegment: Option.ignoreCase.rawValue) }
    }

    var textOptions: TextSearch.Options {
        get {
            var current = savedTextOptions
            current.ignoresCase = ignoresCase
            if options.segmentCount == Option.allCases.count {
                current.matchesWholeWords = options.isSelected(
                    forSegment: Option.wholeWord.rawValue)
                current.isRegularExpression = options.isSelected(
                    forSegment: Option.regularExpression.rawValue)
            }
            return current
        }
        set {
            savedTextOptions = newValue
            ignoresCase = newValue.ignoresCase
            guard options.segmentCount == Option.allCases.count else { return }
            options.setSelected(newValue.matchesWholeWords, forSegment: Option.wholeWord.rawValue)
            options.setSelected(
                newValue.isRegularExpression, forSegment: Option.regularExpression.rawValue)
        }
    }

    func textQuery() -> TextQuery { TextQuery(pattern: field.stringValue, options: textOptions) }

    /// The pattern the bar describes; throws `SearchPattern.ParseError` for bad input.
    func pattern() throws -> SearchPattern {
        let text = field.stringValue
        let fold = ignoresCase
        switch kind {
        case .hex: return try .hex(text)
        case .utf8: return try .text(text, encoding: .utf8, ignoringCase: fold)
        case .utf16LE: return try .text(text, encoding: .utf16LittleEndian, ignoringCase: fold)
        case .utf16BE: return try .text(text, encoding: .utf16BigEndian, ignoringCase: fold)
        }
    }

    /// Whether the replace row shows under the find row (⌥⌘F shows it; closing the bar hides it).
    var showsReplace: Bool {
        get { !replaceField.isHidden }
        set {
            for control in replaceRow { control.isHidden = !newValue }
            rows?.reflow()
        }
    }

    /// Replace's buttons are off while the session is read-only.
    var canReplace: Bool {
        get { replace.isEnabled }
        set {
            replace.isEnabled = newValue
            replaceAndFind.isEnabled = newValue
            replaceAll.isEnabled = newValue
        }
    }

    /// The replacement bytes, read as the find kind says; any length, empty included.
    /// Throws `SearchPattern.ParseError` for bad hex or more than `maxLength` bytes.
    func replacement() throws -> Data {
        let text = replaceField.stringValue
        guard !text.isEmpty else { return Data() }
        let parsed: SearchPattern
        switch kind {
        case .hex: parsed = try .hex(text)
        case .utf8: parsed = try .text(text, encoding: .utf8)
        case .utf16LE: parsed = try .text(text, encoding: .utf16LittleEndian)
        case .utf16BE: parsed = try .text(text, encoding: .utf16BigEndian)
        }
        return Data(parsed.elements.map(\.byte))
    }

    /// Shows progress (0…1) while a search runs; nil hides it.
    func setProgress(_ fraction: Double?) {
        status.progress.isHidden = fraction == nil
        status.progress.doubleValue = fraction ?? 0
        status.needsLayout = true
    }

    func show(_ message: String, isError: Bool = false) {
        statusLabel.stringValue = message
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        statusLabel.toolTip = message
        status.needsLayout = true
    }

    // MARK: Actions

    @objc private func fieldEntered(_ sender: Any?) {
        guard !field.stringValue.isEmpty else { return }
        let backward = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        onFind?(backward ? .backward : .forward)
    }

    @objc private func stepClicked(_ sender: NSSegmentedControl) {
        onFind?(sender.selectedSegment == 0 ? .backward : .forward)
    }

    @objc private func findAllClicked(_ sender: Any?) { onFindAll?() }
    @objc private func doneClicked(_ sender: Any?) { onDone?() }
    @objc private func replaceClicked(_ sender: Any?) { onReplace?() }
    @objc private func replaceAndFindClicked(_ sender: Any?) { onReplaceAndFind?() }
    @objc private func replaceAllClicked(_ sender: Any?) { onReplaceAll?() }

    @objc private func optionsChanged(_ sender: Any?) {
        options.setEnabled(isTextMode || kind != .hex, forSegment: Option.ignoreCase.rawValue)
        let isHex = !isTextMode && kind == .hex
        field.placeholderString = isHex ? "Hex bytes, e.g. 4F 2A" : "Find text"
        if sender != nil { onPatternChange?() }
    }

    func controlTextDidChange(_ notification: Notification) { onPatternChange?() }
}
