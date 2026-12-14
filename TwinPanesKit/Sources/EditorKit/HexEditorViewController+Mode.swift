import AppKit
import TextEditKit
import TwinPanesCore

/// The mode switcher (D69, docs/spec/editors.md#editor-item-and-mode-routing): this controller hosts the text view over
/// the hex view's frame and keeps the header, find bar and status line for both modes.
extension HexEditorViewController {
    @objc func selectMode(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case Self.textSegment: item?.setMode(.text)
        case Self.markdownSegment: item?.setMode(.markdown)
        default: item?.setMode(.hex)
        }
    }

    @objc func showTextMode(_ sender: Any?) { item?.setMode(.text) }
    @objc func showMarkdownMode(_ sender: Any?) { item?.setMode(.markdown) }
    @objc func showHexMode(_ sender: Any?) { item?.setMode(.hex) }

    func syncMode() {
        switch item?.mode {
        case .text: modeControl.selectedSegment = Self.textSegment
        case .markdown: modeControl.selectedSegment = Self.markdownSegment
        default: modeControl.selectedSegment = Self.hexSegment
        }
        syncMarkdownAvailability()
        textController?.setMarkdownSourceHighlighting(item?.mode == .markdown)
    }

    func syncMarkdownAvailability() {
        let reason = item?.markdownUnavailableReason
        let isEnabled = reason == nil
        if modeControl.isEnabled(forSegment: Self.markdownSegment) != isEnabled {
            modeControl.setEnabled(isEnabled, forSegment: Self.markdownSegment)
            modeControl.setToolTip(reason, forSegment: Self.markdownSegment)
        }
    }

    /// Shows the text in place of the hex view. The inspector is a hex control, so it hides
    /// until Hex returns.
    func showText() {
        inspectorWasShown = !inspector.isHidden
        inspector.isHidden = true
        hexView.isHidden = true
        applyVisibility()
        finishModeSwitch(focus: unhideTextSurface())
    }

    /// Keeps both surfaces hidden while the file is checked off the main actor.
    func showTextLoading() {
        inspectorWasShown = !inspector.isHidden
        inspector.isHidden = true
        hexView.isHidden = true
        textController?.view.isHidden = true
        largeTextController?.view.isHidden = true
        applyVisibility()
        finishModeSwitch(focus: view)
    }

    /// Swaps the text view and the large-text viewer while Text is shown.
    func showTextSurface() {
        // Asked before hiding, which moves the keyboard to the window.
        let responder = view.window?.firstResponder as? NSView
        let hadFocus = [textController?.view, largeTextController?.view, findBar].contains {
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
            viewer.readOnlyReason = reason
            viewer.view.isHidden = false
            textController?.view.isHidden = true
            closeFindBar()
            return viewer.textSurface
        }
        let text = prepareText()
        text.view.isHidden = false
        largeTextController?.view.isHidden = true
        return text.textView
    }

    func showHex() {
        textController?.view.isHidden = true
        largeTextController?.view.isHidden = true
        hexView.isHidden = false
        inspector.isHidden = !inspectorWasShown
        applyVisibility()
        updateInspector()
        finishModeSwitch(focus: hexView)
    }

    private func prepareLargeText() -> LargeTextViewController {
        if let largeTextController { return largeTextController }
        let viewer =
            item?.largeTextIndexer.map { LargeTextViewController(indexer: $0) }
            ?? LargeTextViewController()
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
        text.view.isHidden = true
        return text
    }

    private func makeTextController() -> TextModeViewController {
        let step = StepTiming.start("build text view")
        defer { step?.end() }
        let text = TextModeViewController()
        text.setMarkdownSourceHighlighting(item?.mode == .markdown)
        text.setWrapsLines(item?.wrapsLines ?? true)
        text.canEdit = item?.isTextEditable ?? false
        text.onEdit = { [weak self] in self?.item?.applyTextEdit($0) ?? false }
        text.onMultiEdit = { [weak self] in self?.item?.applyTextEdits($0) ?? false }
        text.currentBytes = { [weak self] in self?.item?.snapshot }
        text.onRefusedInput = { [weak self] in self?.item?.reportUnencodable($0) }
        text.onUndo = { [weak self] in self?.item?.undoInText() }
        text.onRedo = { [weak self] in self?.item?.redoInText() }
        text.canUndo = { [weak self] in self?.item?.canUndo ?? false }
        text.canRedo = { [weak self] in self?.item?.canRedo ?? false }
        text.onContentChange = { [weak self] in
            self?.clearFindResults()
            self?.item?.enforceMarkdownBudget()
        }
        text.onSelectionChange = { [weak self] in
            if self?.item?.mode.usesTextSurface == true { self?.item?.updateStatus() }
        }
        addOverHexView(text)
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
