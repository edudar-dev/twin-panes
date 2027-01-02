import AppKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

/// The mode switcher (D69, docs/spec/editors.md#editor-item-and-mode-routing): this controller hosts the text view over
/// the hex view's frame and keeps the header, find bar and status line for both modes.
extension HexEditorViewController {
    @objc func selectMode(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case Self.textSegment: item?.setMode(.text)
        default: item?.setMode(.hex)
        }
    }

    @objc func showTextMode(_ sender: Any?) { item?.setMode(.text) }
    @objc func showHexMode(_ sender: Any?) { item?.setMode(.hex) }
    @objc func toggleFollow(_ sender: Any?) {
        guard let item else { return }
        item.setFollowing(!item.isFollowing)
        syncFollow()
    }
    @objc func toggleMarkdownPreview(_ sender: Any?) { item?.toggleMarkdownPreview() }
    @objc func showMarkdownSource(_ sender: Any?) { item?.setMarkdownLayout(.source) }
    @objc func showMarkdownSplit(_ sender: Any?) { item?.setMarkdownLayout(.split) }
    @objc func showMarkdownPreview(_ sender: Any?) { item?.setMarkdownLayout(.preview) }

    @objc func selectMarkdownLayout(_ sender: NSSegmentedControl) {
        let segments = Self.markdownLayoutSegments
        let layout =
            segments.indices.contains(sender.selectedSegment)
            ? segments[sender.selectedSegment].layout : .source
        item?.setMarkdownLayout(layout)
    }

    func syncTextAvailability() {
        let available = item?.canEnterTextMode ?? true
        modeControl.setEnabled(available, forSegment: Self.textSegment)
        modeControl.setToolTip(
            available ? nil : "Switch the other Text view to Hex or close it to use Text here.",
            forSegment: Self.textSegment)
    }

    func syncMode() {
        syncTextAvailability()
        modeControl.selectedSegment =
            item?.mode == .text ? Self.textSegment : Self.hexSegment
        syncMarkdownAvailability()
        syncFollow()
        textController?.setSyntaxHighlightMode(item?.syntaxHighlightMode)
    }

    func syncFollow() {
        followButton.isHidden = item?.mode.usesTextSurface != true
        followButton.state = item?.isFollowing == true ? .on : .off
        headerRow?.reflow()
    }

    func syncMarkdownAvailability() {
        let showControl =
            item?.mode == .text && item?.isMarkdownType == true && item?.largeText == nil
        markdownLayoutControl.isHidden = !showControl
        let reason = item?.markdownUnavailableReason
        markdownLayoutControl.isEnabled = reason == nil
        markdownLayoutControl.toolTip = reason
        for (index, segment) in Self.markdownLayoutSegments.enumerated() {
            markdownLayoutControl.setToolTip(reason ?? segment.label, forSegment: index)
        }
        let layout = item?.markdownLayout ?? .source
        markdownLayoutControl.selectedSegment = Self.segment(for: layout)
        headerRow?.reflow()
    }

    func syncMarkdownLayout(_ layout: MarkdownLayout) {
        let restoreFocus = hasEditorFocus()
        if let md = markdownController {
            md.setLayout(layout)
            md.splitFraction =
                item?.markdownSplitFraction ?? MarkdownModeViewController.defaultSplitFraction
        }
        syncMarkdownLayoutUI(layout, restoreFocus: restoreFocus)
    }

    func syncMarkdownLayoutUI(_ layout: MarkdownLayout, restoreFocus: Bool? = nil) {
        let shouldRestoreFocus = restoreFocus ?? hasEditorFocus()
        syncMarkdownAvailability()
        syncEncodingPopUp()
        syncLineEndingPopUp()
        syncFindBarMode()
        if shouldRestoreFocus, let window = view.window, let focus = item?.preferredFirstResponder {
            window.makeFirstResponder(focus)
        }
    }

    private func hasEditorFocus() -> Bool {
        guard let window = view.window else { return false }
        let responder = window.firstResponder as? NSView
        if responder === view { return true }
        return [markdownController?.view, textController?.view, markdownLayoutControl]
            .contains { $0.map { responder?.isDescendant(of: $0) == true } ?? false }
    }

    func updateMarkdownDocumentLocation() {
        guard let item else { return }
        let parentFolder = item.url.deletingLastPathComponent()
        let scope = item.markdownFolderGrantScope?(parentFolder)
        markdownController?.updateDocumentLocation(
            parentFolder: parentFolder,
            grantAccess: { _ in (scope != nil, scope) })
    }

    private static func segment(for layout: MarkdownLayout) -> Int {
        markdownLayoutSegments.firstIndex { $0.layout == layout } ?? 0
    }

    /// Shows the text in place of the hex view. The inspector is a hex control, so it hides
    /// until Hex returns.
    func showText() {
        inspectorWasShown = isInspectorShown
        builtInspector?.isHidden = true
        updateChecksumSelection()
        hexView.isHidden = true
        applyVisibility()
        finishModeSwitch(focus: unhideTextSurface())
    }

    /// Keeps both surfaces hidden while the file is checked off the main actor.
    func showTextLoading() {
        inspectorWasShown = isInspectorShown
        builtInspector?.isHidden = true
        updateChecksumSelection()
        hexView.isHidden = true
        (markdownController?.view ?? textController?.view)?.isHidden = true
        largeTextController?.view.isHidden = true
        applyVisibility()
        finishModeSwitch(focus: view)
    }

    /// Swaps the text view and the large-text viewer while Text is shown.
    func showTextSurface() {
        // Asked before hiding, which moves the keyboard to the window.
        let responder = view.window?.firstResponder as? NSView
        let editorView = markdownController?.view ?? textController?.view
        let hadFocus = [editorView, largeTextController?.view, builtFindBar].contains {
            $0.map { responder?.isDescendant(of: $0) == true } ?? false
        }
        let surface = unhideTextSurface()
        syncFindBarMode()
        if hadFocus || responder === view { view.window?.makeFirstResponder(surface) }
    }

    /// Unhides what shows the text, building it the first time, and returns what takes the
    /// keyboard.
    private func unhideTextSurface() -> NSView {
        if let reason = item?.viewerReason {
            let viewer = prepareLargeText()
            viewer.editableTextByteLimit =
                item?.activeEditableTextByteLimit ?? TextModeLimits.fileByteCount
            viewer.readOnlyReason = reason
            viewer.view.isHidden = false
            (markdownController?.view ?? textController?.view)?.isHidden = true
            closeFindBar()
            return viewer.textSurface
        }
        let text = prepareText()
        (markdownController?.view ?? text.view).isHidden = false
        largeTextController?.view.isHidden = true
        return item?.isMarkdownPreviewOnly == true
            ? (markdownController?.preferredFocusView ?? text.textView) : text.textView
    }

    func showHex() {
        (markdownController?.view ?? textController?.view)?.isHidden = true
        largeTextController?.view.isHidden = true
        hexView.isHidden = false
        if inspectorWasShown {
            inspector.isHidden = false
        } else {
            builtInspector?.isHidden = true
        }
        applyVisibility()
        updateInspector()
        finishModeSwitch(focus: hexView)
    }

    private func prepareLargeText() -> LargeTextViewController {
        if let largeTextController { return largeTextController }
        let viewer =
            item?.largeTextIndexer.map { LargeTextViewController(indexer: $0) }
            ?? LargeTextViewController()
        let settings = editorPreferences?.settings ?? .default
        viewer.editableTextByteLimit =
            item?.activeEditableTextByteLimit ?? TextModeLimits.fileByteCount
        viewer.applyAppearance(
            font: EditorAppearance.font(for: settings, zoom: item?.zoom ?? .actualSize),
            colors: EditorAppearance.colors(for: settings))
        viewer.canSave = item?.canSave ?? false
        viewer.wrapsLines = item?.wrapsLargeTextLines ?? false
        viewer.onSwitchToHex = { [weak self] in self?.item?.setMode(.hex) }
        viewer.onStatusChange = { [weak self] in
            if self?.item?.mode.usesTextSurface == true { self?.item?.updateStatus() }
        }
        addOverHexView(viewer)
        largeTextController = viewer
        return viewer
    }

    /// The text view, built and hidden, so it can load before it is shown.
    func prepareText() -> TextModeViewController {
        if let textController { return textController }
        let text = makeTextController()
        (markdownController?.view ?? text.view).isHidden = true
        return text
    }

    private func makeTextController() -> TextModeViewController {
        let step = StepTiming.start("build text view")
        defer { step?.end() }
        let text = TextModeViewController()
        let settings = editorPreferences?.settings ?? .default
        text.detectionByteLimit = item?.activeEditableTextByteLimit ?? TextModeLimits.fileByteCount
        text.applyAppearance(
            font: EditorAppearance.font(for: settings, zoom: item?.zoom ?? .actualSize),
            colors: EditorAppearance.colors(for: settings))
        text.setSyntaxHighlightMode(item?.syntaxHighlightMode)
        text.setWrapsLines(item?.wrapsLines ?? true)
        text.canEdit = item?.isTextEditable ?? false
        text.onEdit = { [weak self] in self?.item?.applyTextEdit($0) ?? false }
        text.onMultiEdit = { [weak self] in self?.item?.applyTextEdits($0) ?? false }
        text.currentBytes = { [weak self] in self?.item?.snapshot }
        text.onRefusedInput = { [weak self] in self?.item?.reportUnencodable($0) }
        text.onUndo = { [weak self] in self?.item?.undoInText() }
        text.onRedo = { [weak self] in self?.item?.redoInText() }
        text.canUndo = { [weak self] in
            self?.item?.isMarkdownPreviewOnly == true ? false : (self?.item?.canUndo ?? false)
        }
        text.canRedo = { [weak self] in
            self?.item?.isMarkdownPreviewOnly == true ? false : (self?.item?.canRedo ?? false)
        }
        text.onContentChange = { [weak self] in
            self?.clearFindResults()
            self?.item?.enforceMarkdownBudget()
        }
        text.onShownTextChange = { [weak self] in
            self?.item?.enforceMarkdownBudget()
            self?.markdownController?.sourceDidChange()
        }
        text.onSelectionChange = { [weak self] in
            self?.roundedBookmark = nil
            if self?.item?.mode.usesTextSurface == true { self?.item?.updateStatus() }
        }
        if let item, item.isMarkdownType {
            let md = MarkdownModeViewController(
                textController: text, parentFolder: item.url.deletingLastPathComponent())
            md.webViewSpare = item.markdownWebViewSpare
            md.theme = settings.theme
            md.previewZoom = item.markdownPreviewZoom
            md.onWillShowPreview = { [weak self] in self?.updateMarkdownDocumentLocation() }
            md.splitFraction = item.markdownSplitFraction
            md.onLayoutChange = { [weak self] newLayout in
                guard let self, let item = self.item, item.markdownLayout != newLayout else {
                    return
                }
                item.markdownLayout = newLayout
                item.updateTextEditability()
                self.syncMarkdownLayoutUI(newLayout)
                item.updateStatus()
                self.view.window?.invalidateRestorableState()
            }
            md.onSplitFractionChange = { [weak self] fraction in
                self?.item?.markdownSplitFraction = fraction
                self?.view.window?.invalidateRestorableState()
            }
            md.onOpenRelativeLink = { [weak self] target in
                guard let self, let item = self.item else { return }
                item.openMarkdownRelativeLink?(item, target)
            }
            md.onRequestFolderGrant = { [weak self] in
                guard let self, let item = self.item else { return }
                item.requestMarkdownFolderGrant?(item, item.url.deletingLastPathComponent())
            }
            md.hasParentFolderGrant = { [weak self] in
                guard let item = self?.item else { return false }
                return item.hasMarkdownFolderGrant?(item.url.deletingLastPathComponent()) ?? false
            }
            addOverHexView(md)
            markdownController = md
        } else {
            addOverHexView(text)
        }
        textController = text
        return text
    }

    private func addOverHexView(_ child: NSViewController) {
        addChild(child)
        let childView = child.view
        childView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(childView)
        NSLayoutConstraint.activate([
            childView.topAnchor.constraint(equalTo: hexView.topAnchor),
            childView.leadingAnchor.constraint(equalTo: hexView.leadingAnchor),
            childView.bottomAnchor.constraint(equalTo: hexView.bottomAnchor),
            childView.trailingAnchor.constraint(equalTo: hexView.trailingAnchor),
        ])
    }

    private func finishModeSwitch(focus: NSView) {
        syncMode()
        syncFindBarMode()
        syncInsertMode()
        view.window?.makeFirstResponder(focus)
        view.window?.invalidateRestorableState()
    }
}
