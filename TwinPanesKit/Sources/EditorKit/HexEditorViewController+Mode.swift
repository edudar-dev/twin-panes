import AppKit
import TextEditKit
import TwinPanesCore

/// The mode switcher (docs/plans/M9a.md, D-f): this controller hosts the text view over
/// the hex view's frame and keeps the header, find bar and status line for both modes.
extension HexEditorViewController {
    @objc func selectMode(_ sender: NSSegmentedControl) {
        item?.setMode(sender.selectedSegment == Self.textSegment ? .text : .hex)
    }

    @objc func showTextMode(_ sender: Any?) { item?.setMode(.text) }
    @objc func showHexMode(_ sender: Any?) { item?.setMode(.hex) }

    func syncMode() {
        modeControl.selectedSegment =
            item?.mode == .text ? Self.textSegment : Self.hexSegment
    }

    /// Shows the text view in place of the hex view, building it the first time. The
    /// inspector is a hex control, so it hides until Hex returns.
    func showText() {
        let text = prepareText()
        text.view.isHidden = false
        hexView.isHidden = true
        inspectorWasShown = isInspectorShown
        builtInspector?.isHidden = true
        applyVisibility()
        finishModeSwitch(focus: text.textView)
    }

    func showHex() {
        textController?.view.isHidden = true
        hexView.isHidden = false
        builtInspector?.isHidden = !inspectorWasShown
        applyVisibility()
        updateInspector()
        finishModeSwitch(focus: hexView)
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
        text.onContentChange = { [weak self] in self?.clearFindResults() }
        text.onSelectionChange = { [weak self] in
            if self?.item?.mode == .text { self?.item?.updateStatus() }
        }
        addChild(text)
        let textView = text.view
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: hexView.topAnchor),
            textView.leadingAnchor.constraint(equalTo: hexView.leadingAnchor),
            textView.bottomAnchor.constraint(equalTo: hexView.bottomAnchor),
            textView.trailingAnchor.constraint(equalTo: hexView.trailingAnchor),
        ])
        textController = text
        return text
    }

    private func finishModeSwitch(focus: NSView) {
        syncMode()
        syncFindBarMode()
        syncInsertMode()
        view.window?.makeFirstResponder(focus)
        view.window?.invalidateRestorableState()
    }
}
