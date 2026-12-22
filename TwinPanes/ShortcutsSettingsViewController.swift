import AppKit
import WorkspaceKit

/// Settings › Shortcuts tab: lists configurable commands by readable name and context,
/// records new key bindings, explains overlapping-scope conflicts before saving, and
/// supports removal and reset to defaults (#17, D21).
@MainActor
final class ShortcutsSettingsViewController: NSViewController, NSTableViewDataSource,
    NSTableViewDelegate, NSSearchFieldDelegate
{
    private enum PendingAction {
        case assign(KeyChord, CommandBindingEntry)
        case reset(CommandBindingEntry)
    }

    private static let commandColumnID = NSUserInterfaceItemIdentifier("command")
    private static let contextColumnID = NSUserInterfaceItemIdentifier("context")
    private static let shortcutColumnID = NSUserInterfaceItemIdentifier("shortcut")

    private let preferences: KeyBindingPreferences
    private var allEntries: [CommandBindingEntry] = []
    private(set) var filteredEntries: [CommandBindingEntry] = []
    private var selectedScopeFilter: BindingScope?
    private var pendingAction: PendingAction?
    nonisolated(unsafe) private var keyMonitor: Any?

    private(set) var isRecording = false

    let searchField = NSSearchField()
    let contextPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let tableView = NSTableView()
    let recordButton = NSButton(title: "Record Shortcut", target: nil, action: nil)
    let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    let resetButton = NSButton(title: "Reset", target: nil, action: nil)
    let resetAllButton = NSButton(title: "Reset All Shortcuts", target: nil, action: nil)

    let bannerBox = NSBox()
    let bannerLabel = NSTextField(wrappingLabelWithString: "")
    let confirmConflictButton = NSButton(title: "Replace", target: nil, action: nil)
    let cancelConflictButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let captionLabel = NSTextField(
        wrappingLabelWithString:
            "Double-click a command or click Record Shortcut to assign a key. Changes apply live to menus, windows, and the function-key bar."
    )

    init(preferences: KeyBindingPreferences) {
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
        preferences.observe(self) { [weak self] in
            self?.reloadEntries(preservingSelection: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        view = container

        configureTopControls()
        configureTable()
        configureBanner()
        configureActionButtons()

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let topRow = NSStackView(views: [searchField, contextPopUp])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 10

        let actionsSpacer = NSView()
        actionsSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let actionsRow = NSStackView(views: [
            recordButton, removeButton, resetButton, actionsSpacer, resetAllButton,
        ])
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 8

        captionLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        captionLabel.textColor = .secondaryLabelColor
        captionLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let stack = NSStackView(views: [topRow, scrollView, bannerBox, actionsRow, captionLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            bannerBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actionsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            captionLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        reloadEntries(preservingSelection: false)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let contentWidth = max(200, view.bounds.width - 40)
        captionLabel.preferredMaxLayoutWidth = contentWidth
        bannerLabel.preferredMaxLayoutWidth = max(180, contentWidth - 20)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopRecording()
    }

    // MARK: Configuration

    private func configureTopControls() {
        searchField.placeholderString = "Filter commands or shortcuts…"
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("shortcutsSearchField")
        searchField.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        contextPopUp.target = self
        contextPopUp.action = #selector(contextFilterChanged(_:))
        contextPopUp.setAccessibilityIdentifier("shortcutsContextPopUp")
        contextPopUp.setContentHuggingPriority(.required, for: .horizontal)
        contextPopUp.setContentCompressionResistancePriority(.required, for: .horizontal)
        contextPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
    }

    private func configureTable() {
        let commandColumn = NSTableColumn(identifier: Self.commandColumnID)
        commandColumn.title = "Command"
        commandColumn.width = 230
        commandColumn.minWidth = 140

        let contextColumn = NSTableColumn(identifier: Self.contextColumnID)
        contextColumn.title = "Context"
        contextColumn.width = 165
        contextColumn.minWidth = 110

        let shortcutColumn = NSTableColumn(identifier: Self.shortcutColumnID)
        shortcutColumn.title = "Shortcut"
        shortcutColumn.width = 175
        shortcutColumn.minWidth = 110

        tableView.addTableColumn(commandColumn)
        tableView.addTableColumn(contextColumn)
        tableView.addTableColumn(shortcutColumn)
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowSizeStyle = .small
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.autoresizingMask = [.width]
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(tableDoubleClicked(_:))
        tableView.setAccessibilityIdentifier("shortcutsTableView")
    }

    private func configureBanner() {
        bannerBox.boxType = .custom
        bannerBox.cornerRadius = 6
        bannerBox.borderWidth = 1
        bannerBox.borderColor = .separatorColor
        bannerBox.fillColor = .controlBackgroundColor
        bannerBox.contentViewMargins = .zero
        bannerBox.isHidden = true
        bannerBox.setAccessibilityIdentifier("shortcutsBannerBox")

        bannerLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        bannerLabel.textColor = .labelColor
        bannerLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        bannerLabel.setAccessibilityIdentifier("shortcutsBannerLabel")

        confirmConflictButton.target = self
        confirmConflictButton.action = #selector(confirmConflict(_:))
        confirmConflictButton.controlSize = .small
        confirmConflictButton.keyEquivalent = "\r"
        confirmConflictButton.setAccessibilityIdentifier("shortcutsConfirmConflict")

        cancelConflictButton.target = self
        cancelConflictButton.action = #selector(cancelConflict(_:))
        cancelConflictButton.controlSize = .small
        cancelConflictButton.setAccessibilityIdentifier("shortcutsCancelConflict")

        let bannerSpacer = NSView()
        bannerSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [
            bannerSpacer, cancelConflictButton, confirmConflictButton,
        ])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let content = NSStackView(views: [bannerLabel, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        content.translatesAutoresizingMaskIntoConstraints = false
        if let boxContent = bannerBox.contentView {
            boxContent.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: boxContent.topAnchor, constant: 8),
                content.leadingAnchor.constraint(equalTo: boxContent.leadingAnchor, constant: 10),
                content.trailingAnchor.constraint(
                    equalTo: boxContent.trailingAnchor, constant: -10),
                content.bottomAnchor.constraint(equalTo: boxContent.bottomAnchor, constant: -8),
                bannerLabel.widthAnchor.constraint(equalTo: content.widthAnchor),
                buttons.widthAnchor.constraint(equalTo: content.widthAnchor),
            ])
        }
    }

    private func configureActionButtons() {
        recordButton.target = self
        recordButton.action = #selector(toggleRecording(_:))
        recordButton.setAccessibilityIdentifier("shortcutsRecordButton")

        removeButton.target = self
        removeButton.action = #selector(removeSelectedBinding(_:))
        removeButton.setAccessibilityIdentifier("shortcutsRemoveButton")

        resetButton.target = self
        resetButton.action = #selector(resetSelectedBinding(_:))
        resetButton.setAccessibilityIdentifier("shortcutsResetButton")

        resetAllButton.target = self
        resetAllButton.action = #selector(resetAllBindings(_:))
        resetAllButton.setAccessibilityIdentifier("shortcutsResetAllButton")
    }

    // MARK: Data & Filtering

    var selectedEntry: CommandBindingEntry? {
        let row = tableView.selectedRow
        guard filteredEntries.indices.contains(row) else { return nil }
        return filteredEntries[row]
    }

    func selectEntry(commandID: CommandID, scope: BindingScope) -> Bool {
        guard
            let index = filteredEntries.firstIndex(where: {
                $0.commandID == commandID && $0.scope == scope
            })
        else { return false }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
        updateButtons()
        return true
    }

    func reloadEntries(preservingSelection: Bool) {
        let previous = preservingSelection ? selectedEntry : nil
        allEntries = preferences.allEntries()
        rebuildContextPopUp()
        applyFilter(selecting: previous)
    }

    private func rebuildContextPopUp() {
        var seen = Set<BindingScope>()
        var scopes: [BindingScope] = []
        for entry in allEntries where seen.insert(entry.scope).inserted {
            scopes.append(entry.scope)
        }
        contextPopUp.removeAllItems()
        let allItem = NSMenuItem(title: "All Contexts", action: nil, keyEquivalent: "")
        allItem.representedObject = nil
        contextPopUp.menu?.addItem(allItem)
        contextPopUp.menu?.addItem(.separator())
        for scope in scopes {
            let item = NSMenuItem(title: scope.displayName, action: nil, keyEquivalent: "")
            item.representedObject = scope.rawValue
            contextPopUp.menu?.addItem(item)
        }
        if let selectedScopeFilter,
            let index = contextPopUp.itemArray.firstIndex(where: {
                ($0.representedObject as? String) == selectedScopeFilter.rawValue
            })
        {
            contextPopUp.selectItem(at: index)
        } else {
            contextPopUp.selectItem(at: 0)
            selectedScopeFilter = nil
        }
    }

    private func applyFilter(selecting previous: CommandBindingEntry? = nil) {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        filteredEntries = allEntries.filter { entry in
            if let selectedScopeFilter, entry.scope != selectedScopeFilter {
                return false
            }
            guard !query.isEmpty else { return true }
            let shortcutText = Self.formattedChords(entry.chords).lowercased()
            return entry.title.lowercased().contains(query)
                || entry.scope.displayName.lowercased().contains(query)
                || entry.commandID.rawValue.lowercased().contains(query)
                || shortcutText.contains(query)
        }
        tableView.reloadData()
        if let previous,
            let index = filteredEntries.firstIndex(where: {
                $0.commandID == previous.commandID && $0.scope == previous.scope
            })
        {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        updateButtons()
    }

    private func updateButtons() {
        let entry = selectedEntry
        recordButton.isEnabled = entry != nil
        recordButton.title = isRecording ? "Press Shortcut… (Esc)" : "Record Shortcut"
        removeButton.isEnabled = !isRecording && (entry?.chords.isEmpty == false)
        resetButton.isEnabled = !isRecording && (entry?.isCustomized == true)
        resetAllButton.isEnabled = !isRecording && preferences.hasCustomBindings
    }

    private static func formattedChords(_ chords: [KeyChord]) -> String {
        chords.isEmpty ? "—" : chords.map(\.description).joined(separator: ", ")
    }

    // MARK: Recording & Conflict Resolution

    func startRecording() {
        guard selectedEntry != nil, !isRecording else { return }
        clearBanner()
        isRecording = true
        updateButtons()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording, event.window === self.view.window else {
                return event
            }
            if let editor = self.searchField.currentEditor(),
                self.view.window?.firstResponder === editor
            {
                self.stopRecording()
                return event
            }
            if let chord = KeyChord(event: event) {
                if chord == .escape {
                    self.stopRecording()
                    return nil
                }
                self.handleRecordedChord(chord)
                return nil
            }
            return event
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        updateButtons()
    }

    /// Processes a captured shortcut for the currently selected command entry.
    /// Validates text-input safety and checks overlapping-scope conflicts before saving.
    func handleRecordedChord(_ chord: KeyChord) {
        stopRecording()
        guard let entry = selectedEntry else { return }
        if let error = chord.validationError(in: entry.scope) {
            showBanner(message: error, action: nil)
            return
        }
        let conflicts = preferences.conflicts(
            assigning: chord, to: entry.commandID, in: entry.scope)
        if !conflicts.isEmpty {
            let text = conflicts.map {
                $0.explanation(assigningTo: entry.title, in: entry.scope)
            }.joined(separator: "\n")
            let confirmTitle =
                conflicts.allSatisfy(\.isStandardMenuShortcut) ? "Assign Anyway" : "Replace"
            showBanner(message: text, action: .assign(chord, entry), confirmTitle: confirmTitle)
            return
        }
        clearBanner()
        _ = preferences.assign(chord, to: entry.commandID, in: entry.scope)
    }

    private func showBanner(
        message: String, action: PendingAction?, confirmTitle: String = "Replace"
    ) {
        pendingAction = action
        bannerLabel.stringValue = message
        confirmConflictButton.title = confirmTitle
        confirmConflictButton.isHidden = action == nil
        cancelConflictButton.title = action == nil ? "Dismiss" : "Cancel"
        bannerBox.isHidden = false
    }

    private func clearBanner() {
        pendingAction = nil
        bannerLabel.stringValue = ""
        bannerBox.isHidden = true
    }

    // MARK: Actions

    @objc private func contextFilterChanged(_ sender: NSPopUpButton) {
        stopRecording()
        clearBanner()
        if let raw = sender.selectedItem?.representedObject as? String {
            selectedScopeFilter = BindingScope(rawValue: raw)
        } else {
            selectedScopeFilter = nil
        }
        applyFilter(selecting: selectedEntry)
    }

    @objc private func tableDoubleClicked(_ sender: NSTableView) {
        guard selectedEntry != nil else { return }
        startRecording()
    }

    @objc private func toggleRecording(_ sender: Any?) {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    @objc private func removeSelectedBinding(_ sender: Any?) {
        stopRecording()
        clearBanner()
        guard let entry = selectedEntry else { return }
        preferences.removeBindings(for: entry.commandID, in: entry.scope)
    }

    @objc private func resetSelectedBinding(_ sender: Any?) {
        stopRecording()
        guard let entry = selectedEntry else { return }
        let conflicts = preferences.conflicts(restoring: entry.commandID, in: entry.scope)
        if !conflicts.isEmpty {
            let text = conflicts.map {
                $0.explanation(assigningTo: entry.title, in: entry.scope)
            }.joined(separator: "\n")
            showBanner(message: text, action: .reset(entry))
            return
        }
        clearBanner()
        preferences.resetBindings(for: entry.commandID, in: entry.scope)
    }

    @objc private func resetAllBindings(_ sender: Any?) {
        stopRecording()
        clearBanner()
        preferences.resetAllToDefaults()
    }

    @objc private func confirmConflict(_ sender: Any?) {
        guard let pendingAction else { return }
        clearBanner()
        switch pendingAction {
        case .assign(let chord, let entry):
            _ = preferences.assign(
                chord, to: entry.commandID, in: entry.scope, resolvingConflicts: true)
        case .reset(let entry):
            preferences.resetBindings(
                for: entry.commandID, in: entry.scope, resolvingConflicts: true)
        }
    }

    @objc private func cancelConflict(_ sender: Any?) {
        clearBanner()
    }

    // MARK: NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSSearchField === searchField else { return }
        stopRecording()
        clearBanner()
        applyFilter(selecting: selectedEntry)
    }

    // MARK: NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredEntries.count
    }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        guard let columnID = tableColumn?.identifier, filteredEntries.indices.contains(row) else {
            return nil
        }
        let entry = filteredEntries[row]
        let cell =
            tableView.makeView(withIdentifier: columnID, owner: self) as? NSTableCellView
            ?? makeCell(identifier: columnID)
        guard let field = cell.textField else { return cell }

        switch columnID {
        case Self.commandColumnID:
            field.stringValue = entry.title
            field.font =
                entry.isCustomized
                ? .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
                : .systemFont(ofSize: NSFont.systemFontSize)
            field.textColor = .labelColor
        case Self.contextColumnID:
            field.stringValue = entry.scope.displayName
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.textColor = .secondaryLabelColor
        case Self.shortcutColumnID:
            field.stringValue = Self.formattedChords(entry.chords)
            field.font =
                entry.isCustomized
                ? .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
                : .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            field.textColor = entry.chords.isEmpty ? .tertiaryLabelColor : .labelColor
        default:
            break
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        stopRecording()
        clearBanner()
        updateButtons()
    }

    private func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let field = NSTextField(labelWithString: "")
        field.lineBreakMode = .byTruncatingTail
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
