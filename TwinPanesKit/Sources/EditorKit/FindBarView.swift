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
    let ignoreCase = NSButton(checkboxWithTitle: "Ignore Case", target: nil, action: nil)
    let wholeWord = NSButton(checkboxWithTitle: "Whole Word", target: nil, action: nil)
    let regularExpression = NSButton(
        checkboxWithTitle: "Regular Expression", target: nil, action: nil)
    private let steps = NSSegmentedControl()
    let findAll = NSButton(title: "Find All", target: nil, action: nil)
    let statusLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let done = NSButton(title: "Done", target: nil, action: nil)
    let replaceField = NSTextField()
    private let replace = NSButton(title: "Replace", target: nil, action: nil)
    private let replaceAndFind = NSButton(title: "Replace & Find", target: nil, action: nil)
    private let replaceAll = NSButton(title: "Replace All", target: nil, action: nil)
    private var replaceRow: [NSControl] { [replaceField, replace, replaceAndFind, replaceAll] }
    private var hexIgnoresCase = false
    private var savedTextOptions = TextSearch.Options()
    private var height: NSLayoutConstraint?
    private static let rowHeight: CGFloat = 32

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
        ignoreCase.target = self
        ignoreCase.action = #selector(optionsChanged(_:))
        ignoreCase.setAccessibilityIdentifier("findIgnoreCase")
        for option in [wholeWord, regularExpression] {
            option.target = self
            option.action = #selector(optionsChanged(_:))
            option.isHidden = true
        }
        wholeWord.setAccessibilityIdentifier("findWholeWord")
        regularExpression.setAccessibilityIdentifier("findRegularExpression")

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
        done.target = self
        done.action = #selector(doneClicked(_:))
        replace.target = self
        replace.action = #selector(replaceClicked(_:))
        replaceAndFind.target = self
        replaceAndFind.action = #selector(replaceAndFindClicked(_:))
        replaceAll.target = self
        replaceAll.action = #selector(replaceAllClicked(_:))
        replaceField.setAccessibilityIdentifier("replaceField")

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setAccessibilityIdentifier("findStatus")
        progress.style = .bar
        progress.controlSize = .small
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true

        let controls: [NSControl] = [
            kindPopUp, ignoreCase, wholeWord, regularExpression, steps, findAll, done, replaceField,
            replace, replaceAndFind,
            replaceAll,
        ]
        for control in controls {
            control.controlSize = .small
            control.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        field.controlSize = .small

        let row = NSStackView(views: [
            kindPopUp, field, ignoreCase, wholeWord, regularExpression, steps, findAll,
            statusLabel, progress, done,
        ])
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        // The replace row lines up under the find field, so it is laid out by hand.
        for control in replaceRow {
            control.translatesAutoresizingMaskIntoConstraints = false
            control.isHidden = true
            addSubview(control)
        }
        let height = heightAnchor.constraint(equalToConstant: Self.rowHeight)
        self.height = height
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.rowHeight / 2),
            height,
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            progress.widthAnchor.constraint(equalToConstant: 80),
            replaceField.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            replaceField.widthAnchor.constraint(equalTo: field.widthAnchor),
            replaceField.centerYAnchor.constraint(
                equalTo: topAnchor, constant: Self.rowHeight * 1.5),
            replace.leadingAnchor.constraint(equalTo: replaceField.trailingAnchor, constant: 8),
            replace.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceAndFind.leadingAnchor.constraint(equalTo: replace.trailingAnchor, constant: 8),
            replaceAndFind.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceAll.leadingAnchor.constraint(
                equalTo: replaceAndFind.trailingAnchor, constant: 8),
            replaceAll.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
        ])
        // The bar joins a window that already has its key view loop, so it says itself
        // where Tab goes from the find field.
        field.nextKeyView = replaceField
        optionsChanged(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The narrowest the bar gets on `surface`. The editor keeps at least this width
    /// before the bar is built, so building it never moves the panel divider.
    static func minimumWidth(for surface: Surface) -> CGFloat {
        if let width = measuredWidths[surface] { return width }
        let bar = FindBarView(frame: .zero)
        bar.apply(surface)
        let width = bar.fittingSize.width
        measuredWidths[surface] = width
        return width
    }

    /// Measured once per process: the widths come from the system's control metrics.
    private static var measuredWidths: [Surface: CGFloat] = [:]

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
                hexIgnoresCase = ignoreCase.state == .on
                textOptions = savedTextOptions
            } else {
                savedTextOptions = textOptions
                ignoreCase.state = hexIgnoresCase ? .on : .off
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
        let hideAdvanced = !isTextMode || isLargeTextMode || isMarkdownPreviewMode
        wholeWord.isHidden = hideAdvanced
        regularExpression.isHidden = hideAdvanced
        findAll.isHidden = isMarkdownPreviewMode
    }

    var textOptions: TextSearch.Options {
        get {
            TextSearch.Options(
                ignoresCase: ignoreCase.state == .on, matchesWholeWords: wholeWord.state == .on,
                isRegularExpression: regularExpression.state == .on)
        }
        set {
            ignoreCase.state = newValue.ignoresCase ? .on : .off
            wholeWord.state = newValue.matchesWholeWords ? .on : .off
            regularExpression.state = newValue.isRegularExpression ? .on : .off
        }
    }

    func textQuery() -> TextQuery { TextQuery(pattern: field.stringValue, options: textOptions) }

    /// The pattern the bar describes; throws `SearchPattern.ParseError` for bad input.
    func pattern() throws -> SearchPattern {
        let text = field.stringValue
        let fold = ignoreCase.state == .on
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
            height?.constant = newValue ? Self.rowHeight * 2 : Self.rowHeight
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
        progress.isHidden = fraction == nil
        progress.doubleValue = fraction ?? 0
    }

    func show(_ status: String, isError: Bool = false) {
        statusLabel.stringValue = status
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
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
        ignoreCase.isEnabled = isTextMode || kind != .hex
        let isHex = !isTextMode && kind == .hex
        field.placeholderString = isHex ? "Hex bytes, e.g. 4F 2A" : "Find text"
        replaceField.placeholderString = isHex ? "Replace with hex bytes" : "Replace with"
        if sender != nil { onPatternChange?() }
    }

    func controlTextDidChange(_ notification: Notification) { onPatternChange?() }
}
