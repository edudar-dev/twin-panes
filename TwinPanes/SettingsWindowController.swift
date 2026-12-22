import AppKit
import HexViewKit
import TwinPanesCore
import WorkspaceKit

/// Native macOS Settings window for global editor and display preferences (#15).
///
/// Global choices (font, colors, default hex bytes per row, and editable-text size limit)
/// persist in `UserDefaults` and apply live without discarding open files, unsaved edits,
/// or undo history. Per-view choices (mode, wrap, insert/overwrite, encoding override,
/// selection, scroll) stay on each tab.
@MainActor
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private static let margin: CGFloat = 20
    private static let sectionSpacing: CGFloat = 14
    private static let rowSpacing: CGFloat = 8
    private static let columnSpacing: CGFloat = 10
    private static let labelWidth: CGFloat = 156
    private static let windowWidth: CGFloat = 468
    private static let shortcutsWindowSize = NSSize(width: 660, height: 500)

    enum Tab: Int, CaseIterable {
        case general = 0
        case shortcuts = 1

        var title: String {
            switch self {
            case .general: "General"
            case .shortcuts: "Shortcuts"
            }
        }
    }

    private let editorPreferences: EditorPreferences
    private let hexViewPreferences: HexViewPreferences
    private var isSyncingControls = false
    private var generalContentSize = NSSize(width: windowWidth, height: 500)

    let tabControl = NSSegmentedControl(
        labels: Tab.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    let tabView = NSTabView()
    let shortcutsController: ShortcutsSettingsViewController

    let appearanceControl = NSSegmentedControl(
        labels: AppAppearance.allCases.map(\.displayName),
        trackingMode: .selectOne, target: nil, action: nil)
    let themePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let fontPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let fontSizeField = NSTextField(string: "")
    let fontSizeStepper = NSStepper()
    let bytesPerRowPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let editableLimitField = NSTextField(string: "")
    let editableLimitStepper = NSStepper()
    let restoreDefaultsButton = NSButton(title: "Restore Defaults", target: nil, action: nil)

    enum ColorRole: Int, CaseIterable {
        case text, background, gutterText, modifiedBytes, findHighlight

        var label: String {
            switch self {
            case .text: "Text:"
            case .background: "Background:"
            case .gutterText: "Offsets & Line Numbers:"
            case .modifiedBytes: "Modified Bytes:"
            case .findHighlight: "Find Highlight:"
            }
        }

        var accessibilityID: String {
            switch self {
            case .text: "settingsColorText"
            case .background: "settingsColorBackground"
            case .gutterText: "settingsColorGutter"
            case .modifiedBytes: "settingsColorModifiedBytes"
            case .findHighlight: "settingsColorFindHighlight"
            }
        }
    }

    private(set) var colorWells: [ColorRole: NSColorWell] = [:]
    private(set) var colorResetButtons: [ColorRole: NSButton] = [:]

    init(
        editorPreferences: EditorPreferences,
        hexViewPreferences: HexViewPreferences,
        keyBindingPreferences: KeyBindingPreferences
    ) {
        self.editorPreferences = editorPreferences
        self.hexViewPreferences = hexViewPreferences
        self.shortcutsController = ShortcutsSettingsViewController(
            preferences: keyBindingPreferences)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 420),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = "Settings"
        window.minSize = NSSize(width: Self.windowWidth, height: 420)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        super.init(window: window)
        let generalContent = makeContent()
        let generalFitting = generalContent.fittingSize
        generalContentSize = NSSize(
            width: max(Self.windowWidth, generalFitting.width),
            height: generalFitting.height + 46)
        let root = makeTabbedRoot(generalView: generalContent)
        window.contentView = root
        window.setContentSize(generalContentSize)
        window.delegate = self
        window.center()
        syncControls()
        editorPreferences.observe(self) { [weak self] _ in self?.syncControls() }
        hexViewPreferences.observe(self) { [weak self] _ in self?.syncControls() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func selectTab(_ tab: Tab) {
        if tab != .shortcuts { shortcutsController.stopRecording() }
        tabControl.selectedSegment = tab.rawValue
        tabView.selectTabViewItem(at: tab.rawValue)
        guard let window else { return }
        let targetSize = tab == .general ? generalContentSize : Self.shortcutsWindowSize
        window.minSize =
            tab == .shortcuts
            ? NSSize(width: 580, height: 420)
            : NSSize(width: Self.windowWidth, height: 420)
        let currentFrame = window.frame
        let newFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetSize))
        let anchored = NSRect(
            x: currentFrame.origin.x,
            y: currentFrame.maxY - newFrame.height,
            width: newFrame.width,
            height: newFrame.height)
        window.setFrame(anchored, display: true)
    }

    func windowWillClose(_ notification: Notification) {
        shortcutsController.stopRecording()
    }

    func windowDidResignKey(_ notification: Notification) {
        shortcutsController.stopRecording()
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        guard let tab = Tab(rawValue: sender.selectedSegment) else { return }
        selectTab(tab)
    }

    private func makeTabbedRoot(generalView: NSView) -> NSView {
        tabControl.segmentStyle = .automatic
        tabControl.selectedSegment = Tab.general.rawValue
        tabControl.target = self
        tabControl.action = #selector(tabChanged(_:))
        tabControl.setAccessibilityIdentifier("settingsTabControl")

        let header = NSView()
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(tabControl)
        let divider = separator()
        divider.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(divider)

        tabView.tabViewType = .noTabsNoBorder
        let generalItem = NSTabViewItem(identifier: "general")
        generalItem.label = Tab.general.title
        generalItem.view = generalView
        let shortcutsItem = NSTabViewItem(identifier: "shortcuts")
        shortcutsItem.label = Tab.shortcuts.title
        shortcutsItem.view = shortcutsController.view
        tabView.addTabViewItem(generalItem)
        tabView.addTabViewItem(shortcutsItem)
        tabView.selectTabViewItem(at: Tab.general.rawValue)

        let root = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        tabView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)
        root.addSubview(tabView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabControl.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            tabControl.topAnchor.constraint(equalTo: header.topAnchor, constant: 10),
            tabControl.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -10),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            tabView.topAnchor.constraint(equalTo: header.bottomAnchor),
            tabView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        return root
    }

    // MARK: Layout

    private func makeContent() -> NSView {
        configureAppearanceControls()
        configureFontControls()
        configureHexControls()
        configureLimitControls()
        restoreDefaultsButton.target = self
        restoreDefaultsButton.action = #selector(restoreDefaults(_:))
        restoreDefaultsButton.setAccessibilityIdentifier("settingsRestoreDefaults")

        let appearanceGrid = makeGrid(rows: [
            [rowLabel("Appearance:"), appearanceControl],
            [rowLabel("Theme:"), themePopUp],
        ])
        let appearanceCaption = caption(
            "Appearance chooses System, Light, or Dark Mode; Theme sets colors across "
                + "browser, editors, syntax highlighting, and previews.")

        let editorGrid = makeGrid(rows: [
            [rowLabel("Font:"), fontPopUp],
            [
                rowLabel("Font Size:"),
                numberRow(field: fontSizeField, stepper: fontSizeStepper, unit: "pt"),
            ],
            [rowLabel("Hex Bytes per Row:"), bytesPerRowPopUp],
        ])

        var colorRows: [[NSView]] = []
        for role in ColorRole.allCases {
            let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 22))
            well.supportsAlpha = false
            well.tag = role.rawValue
            well.target = self
            well.action = #selector(colorWellChanged(_:))
            well.setAccessibilityIdentifier(role.accessibilityID)
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.heightAnchor.constraint(equalToConstant: 22).isActive = true

            let reset = NSButton(title: "Default", target: self, action: #selector(resetColor(_:)))
            reset.controlSize = .small
            reset.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            reset.tag = role.rawValue
            reset.setAccessibilityIdentifier("\(role.accessibilityID)Reset")

            colorWells[role] = well
            colorResetButtons[role] = reset
            let control = NSStackView(views: [well, reset, NSView()])
            control.orientation = .horizontal
            control.alignment = .centerY
            control.spacing = 8
            colorRows.append([rowLabel(role.label), control])
        }
        let colorGrid = makeGrid(rows: colorRows)
        let colorCaption = caption(
            "Unset colors follow the active theme and Light/Dark Mode automatically.")

        let limitGrid = makeGrid(rows: [
            [
                rowLabel("Editable Text Limit:"),
                numberRow(field: editableLimitField, stepper: editableLimitStepper, unit: "MiB"),
            ]
        ])
        let limitCaption = caption(
            "Files above this open in the read-only viewer (~6.5× memory in TextKit 2; "
                + "\(EditorSettings.minEditableTextLimitMiB)–\(EditorSettings.maxEditableTextLimitMiB) MiB). "
                + "Open tabs keep their edits and undo history.")

        let footer = NSStackView(views: [
            caption("Changes apply live to open editors."),
            NSView(),
            restoreDefaultsButton,
        ])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        let stack = NSStackView(views: [
            sectionHeading("Appearance"),
            appearanceGrid,
            appearanceCaption,
            separator(),
            sectionHeading("Editor & Hex Display"),
            editorGrid,
            separator(),
            sectionHeading("Colors"),
            colorGrid,
            colorCaption,
            separator(),
            sectionHeading("Large Files"),
            limitGrid,
            limitCaption,
            separator(),
            footer,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Self.rowSpacing
        stack.setCustomSpacing(Self.sectionSpacing, after: appearanceCaption)
        stack.setCustomSpacing(Self.sectionSpacing, after: editorGrid)
        stack.setCustomSpacing(Self.sectionSpacing, after: colorCaption)
        stack.setCustomSpacing(Self.sectionSpacing, after: limitCaption)

        let container = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.margin),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.margin),
            stack.trailingAnchor.constraint(
                equalTo: container.trailingAnchor, constant: -Self.margin),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -Self.margin),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        for view in stack.views where view is NSBox {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return container
    }

    private func configureAppearanceControls() {
        appearanceControl.segmentStyle = .automatic
        appearanceControl.target = self
        appearanceControl.action = #selector(appearanceChanged(_:))
        appearanceControl.setAccessibilityIdentifier("settingsAppearanceControl")

        themePopUp.removeAllItems()
        for theme in AppTheme.allCases {
            let item = NSMenuItem(title: theme.displayName, action: nil, keyEquivalent: "")
            item.representedObject = theme.rawValue
            themePopUp.menu?.addItem(item)
        }
        themePopUp.target = self
        themePopUp.action = #selector(themeChanged(_:))
        themePopUp.setAccessibilityIdentifier("settingsThemePopUp")
        themePopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true
    }

    private func configureFontControls() {
        fontPopUp.removeAllItems()
        let systemItem = NSMenuItem(
            title: "System Monospaced", action: nil, keyEquivalent: "")
        systemItem.representedObject = nil
        fontPopUp.menu?.addItem(systemItem)
        let families = EditorAppearance.availableMonospacedFontFamilies()
        if !families.isEmpty {
            fontPopUp.menu?.addItem(.separator())
            for family in families {
                let item = NSMenuItem(title: family, action: nil, keyEquivalent: "")
                item.representedObject = family
                fontPopUp.menu?.addItem(item)
            }
        }
        fontPopUp.target = self
        fontPopUp.action = #selector(fontChanged(_:))
        fontPopUp.setAccessibilityIdentifier("settingsFontPopUp")
        fontPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        fontSizeField.delegate = self
        fontSizeField.alignment = .right
        fontSizeField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        fontSizeField.setAccessibilityIdentifier("settingsFontSizeField")

        fontSizeStepper.minValue = EditorSettings.minFontSize
        fontSizeStepper.maxValue = EditorSettings.maxFontSize
        fontSizeStepper.increment = 1
        fontSizeStepper.valueWraps = false
        fontSizeStepper.target = self
        fontSizeStepper.action = #selector(fontSizeStepperChanged(_:))
        fontSizeStepper.setAccessibilityIdentifier("settingsFontSizeStepper")
    }

    private func configureHexControls() {
        bytesPerRowPopUp.removeAllItems()
        for (title, value) in [("8", 8), ("16", 16), ("32", 32), ("Fit Window", 0)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = value
            bytesPerRowPopUp.menu?.addItem(item)
        }
        bytesPerRowPopUp.target = self
        bytesPerRowPopUp.action = #selector(bytesPerRowChanged(_:))
        bytesPerRowPopUp.setAccessibilityIdentifier("settingsBytesPerRowPopUp")
        bytesPerRowPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
    }

    private func configureLimitControls() {
        editableLimitField.delegate = self
        editableLimitField.alignment = .right
        editableLimitField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        editableLimitField.setAccessibilityIdentifier("settingsEditableLimitField")

        editableLimitStepper.minValue = Double(EditorSettings.minEditableTextLimitMiB)
        editableLimitStepper.maxValue = Double(EditorSettings.maxEditableTextLimitMiB)
        editableLimitStepper.increment = 1
        editableLimitStepper.valueWraps = false
        editableLimitStepper.target = self
        editableLimitStepper.action = #selector(editableLimitStepperChanged(_:))
        editableLimitStepper.setAccessibilityIdentifier("settingsEditableLimitStepper")
    }

    private func makeGrid(rows: [[NSView]]) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = Self.rowSpacing
        grid.columnSpacing = Self.columnSpacing
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = Self.labelWidth
        grid.yPlacement = .center
        return grid
    }

    private func numberRow(field: NSTextField, stepper: NSStepper, unit: String) -> NSView {
        let unitLabel = NSTextField(labelWithString: unit)
        unitLabel.textColor = .secondaryLabelColor
        let row = NSStackView(views: [field, stepper, unitLabel, NSView()])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    private func sectionHeading(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return field
    }

    private func rowLabel(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .right
        return field
    }

    private func caption(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = Self.windowWidth - 2 * Self.margin
        return field
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    // MARK: Sync

    func syncControls() {
        isSyncingControls = true
        defer { isSyncingControls = false }

        let settings = editorPreferences.settings
        if let index = AppAppearance.allCases.firstIndex(of: settings.appearance) {
            appearanceControl.selectedSegment = index
        }
        if let index = themePopUp.itemArray.firstIndex(where: {
            ($0.representedObject as? String) == settings.theme.rawValue
        }) {
            themePopUp.selectItem(at: index)
        }
        if let fontName = settings.fontName {
            if let index = fontPopUp.itemArray.firstIndex(where: {
                ($0.representedObject as? String) == fontName
            }) {
                fontPopUp.selectItem(at: index)
            } else {
                let custom = NSMenuItem(title: fontName, action: nil, keyEquivalent: "")
                custom.representedObject = fontName
                fontPopUp.menu?.addItem(custom)
                fontPopUp.select(custom)
            }
        } else {
            fontPopUp.selectItem(at: 0)
        }

        fontSizeField.stringValue = Self.formatFontSize(settings.fontSize)
        fontSizeStepper.doubleValue = settings.fontSize

        let bytesValue: Int
        if case .fixed(let count) = hexViewPreferences.options.bytesPerRow {
            bytesValue = count
        } else {
            bytesValue = 0
        }
        if let index = bytesPerRowPopUp.itemArray.firstIndex(where: {
            ($0.representedObject as? Int) == bytesValue
        }) {
            bytesPerRowPopUp.selectItem(at: index)
        }

        let resolvedColors = EditorAppearance.colors(for: settings)
        for role in ColorRole.allCases {
            let overrideColor = override(for: role, in: settings.colors)
            colorWells[role]?.color = resolvedColor(for: role, in: resolvedColors)
            colorResetButtons[role]?.isEnabled = overrideColor != nil
        }

        editableLimitField.stringValue = "\(settings.editableTextLimitMiB)"
        editableLimitStepper.integerValue = settings.editableTextLimitMiB

        let isAllDefault =
            settings == .default && hexViewPreferences.options.bytesPerRow == .fixed(16)
        restoreDefaultsButton.isEnabled = !isAllDefault
    }

    private func override(
        for role: ColorRole, in overrides: EditorColorOverrides
    ) -> EditorRGBColor? {
        switch role {
        case .text: overrides.text
        case .background: overrides.background
        case .gutterText: overrides.gutterText
        case .modifiedBytes: overrides.modifiedBytes
        case .findHighlight: overrides.findHighlight
        }
    }

    private func resolvedColor(for role: ColorRole, in colors: EditorColors) -> NSColor {
        switch role {
        case .text: colors.text
        case .background: colors.background
        case .gutterText: colors.gutterText
        case .modifiedBytes: colors.modifiedBytes
        case .findHighlight: colors.findHighlight
        }
    }

    private static func formatFontSize(_ size: Double) -> String {
        size.rounded() == size ? "\(Int(size))" : String(format: "%.1f", size)
    }

    // MARK: Actions

    @objc private func appearanceChanged(_ sender: NSSegmentedControl) {
        guard !isSyncingControls,
            AppAppearance.allCases.indices.contains(sender.selectedSegment)
        else { return }
        editorPreferences.settings.appearance = AppAppearance.allCases[sender.selectedSegment]
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        guard !isSyncingControls,
            let raw = sender.selectedItem?.representedObject as? String,
            let theme = AppTheme(rawValue: raw)
        else { return }
        editorPreferences.settings.theme = theme
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        guard !isSyncingControls else { return }
        editorPreferences.settings.fontName = sender.selectedItem?.representedObject as? String
    }

    @objc private func fontSizeStepperChanged(_ sender: NSStepper) {
        guard !isSyncingControls else { return }
        editorPreferences.settings.fontSize = sender.doubleValue
    }

    @objc private func bytesPerRowChanged(_ sender: NSPopUpButton) {
        guard !isSyncingControls,
            let raw = sender.selectedItem?.representedObject as? Int
        else { return }
        hexViewPreferences.options.bytesPerRow = raw == 0 ? .autoFit : .fixed(raw)
    }

    @objc private func colorWellChanged(_ sender: NSColorWell) {
        guard !isSyncingControls,
            let role = ColorRole(rawValue: sender.tag),
            let rgb = EditorAppearance.rgbColor(from: sender.color)
        else { return }
        setOverride(rgb, for: role)
    }

    @objc private func resetColor(_ sender: NSButton) {
        guard !isSyncingControls, let role = ColorRole(rawValue: sender.tag) else { return }
        setOverride(nil, for: role)
    }

    private func setOverride(_ value: EditorRGBColor?, for role: ColorRole) {
        switch role {
        case .text: editorPreferences.settings.colors.text = value
        case .background: editorPreferences.settings.colors.background = value
        case .gutterText: editorPreferences.settings.colors.gutterText = value
        case .modifiedBytes: editorPreferences.settings.colors.modifiedBytes = value
        case .findHighlight: editorPreferences.settings.colors.findHighlight = value
        }
    }

    @objc private func editableLimitStepperChanged(_ sender: NSStepper) {
        guard !isSyncingControls else { return }
        editorPreferences.settings.editableTextLimitMiB = sender.integerValue
    }

    @objc func restoreDefaults(_ sender: Any?) {
        editorPreferences.resetToDefaults()
        hexViewPreferences.options.bytesPerRow = .fixed(16)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isSyncingControls, let field = obj.object as? NSTextField else { return }
        if field === fontSizeField {
            if let parsed = Double(
                field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                editorPreferences.settings.fontSize = parsed
            }
            syncControls()
        } else if field === editableLimitField {
            if let parsed = Int(
                field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                editorPreferences.settings.editableTextLimitMiB = parsed
            }
            syncControls()
        }
    }
}
