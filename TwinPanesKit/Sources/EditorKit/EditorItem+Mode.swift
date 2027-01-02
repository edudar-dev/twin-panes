import AppKit
import HexViewKit
import TextEditKit
import TwinPanesCore
import UniformTypeIdentifiers

/// Switching between the text and hex views of one session (D69, docs/spec/editors.md#editor-item-and-mode-routing).
extension EditorItem {
    var markdownUnavailableReason: String? {
        guard isMarkdownType else { return nil }
        if lacksMarkdownHost { return "Reopen this file to preview it as Markdown" }
        if length > EditorMode.markdownByteLimit { return "Markdown is limited to 3 MiB" }
        if mode == .text, viewerReason == .lineTooLong {
            return "This file has a line too long for Markdown editing"
        }
        return nil
    }

    /// Structured format recognized for Text-mode syntax highlighting via `PreviewClassifier`.
    public var structuredFormat: StructuredFormat? {
        guard !isMarkdownType else { return nil }
        return PreviewClassifier.classify(
            type: fileType ?? .data,
            fileExtension: url.pathExtension,
            isDirectory: false,
            isPackage: false
        ).structuredFormat
    }

    /// Active syntax highlighting mode for this tab in editable Text mode, capped at 3 MiB.
    public var syntaxHighlightMode: SyntaxHighlightMode? {
        guard mode == .text, viewerReason == nil,
            length <= EditorMode.syntaxHighlightByteLimit
        else { return nil }
        if isMarkdownType { return .markdown }
        if let format = structuredFormat { return .structured(format) }
        return nil
    }

    public var isMarkdownHighlightingEnabled: Bool {
        syntaxHighlightMode == .markdown
    }

    public var canUseMarkdownPreview: Bool { isMarkdownHighlightingEnabled && !lacksMarkdownHost }

    /// Whether the text view was built without the Markdown host because the file wasn't
    /// Markdown then (Save As to a `.md` name). Rehosting a live text view isn't supported,
    /// so such a tab stays source-only until it is reopened.
    private var lacksMarkdownHost: Bool {
        controller.textController != nil && controller.markdownController == nil
    }

    /// A session permits only one Text surface, including while preflight runs.
    var canEnterTextMode: Bool { !otherViews.contains { $0.mode == .text } }

    private var otherViews: [EditorItem] {
        session.attachedViews.compactMap { $0 as? EditorItem }.filter { $0 !== self }
    }

    func refreshOtherTextControls() {
        for peer in otherViews where peer.controller.isViewLoaded {
            peer.controller.syncTextAvailability()
        }
    }

    /// Hex normally caches the decoded document for a quick return to Text. Drop
    /// that cache before another tab builds its own TextKit stack.
    private func releaseTextSurface() {
        guard let text = controller.textController else { return }
        let child: NSViewController = controller.markdownController ?? text
        child.view.removeFromSuperview()
        child.removeFromParent()
        controller.markdownController = nil
        controller.textController = nil
        shownText = nil
        textRevision = nil
    }

    /// Shows `newMode`, keeping the session, its undo history and dirty state, and
    /// carrying the selection across.
    public func setMode(_ newMode: EditorMode) {
        guard newMode != mode else { return }
        if newMode == .text {
            guard canEnterTextMode else { return }
            for peer in otherViews { peer.releaseTextSurface() }
        }
        controller.roundedBookmark = nil
        let step = StepTiming.start("set mode")
        defer { step?.end() }
        controller.textController?.endComposition()
        modeSwitchCount += 1
        lastTyping = nil
        _ = controller.view
        switch newMode {
        case .text: switchToText()
        case .hex: switchToHex()
        }
        refreshOtherTextControls()
        updateStatus()
    }

    /// Picks the mode a newly opened tab starts in (D-f). Call once, right after creating
    /// a tab that isn't a restored one.
    public func openInDefaultMode() {
        guard mode == .hex else { return }
        setMode(
            EditorMode.defaultMode(
                isTextType: fileType?.conforms(to: .text) == true,
                isMarkdownType: isMarkdownType, byteCount: length))
    }

    public var isMarkdownType: Bool {
        let fileExtension = url.pathExtension.lowercased()
        if fileExtension == "md" || fileExtension == "markdown" { return true }
        guard let markdown = UTType("net.daringfireball.markdown") else { return false }
        return fileType?.conforms(to: markdown) == true
    }

    /// Whether the file's name says it holds text (D-f). Files without a known type
    /// aren't assumed to.
    private var fileType: UTType? {
        UTType(filenameExtension: url.pathExtension)
    }

    /// The text view, while this tab owns the cached Text surface.
    public var textView: NSTextView? { textEditor?.textView }

    /// Returns once the text view shows the session's current text.
    public func finishTextLoad() async {
        await defaultModeLoad?.value
        await textRewrite?.value
        await textLoad?.value
        await textSync?.value
    }

    private func switchToText() {
        mode = .text
        activeEditableTextByteLimit = editableTextByteLimit
        controller.textController?.detectionByteLimit = activeEditableTextByteLimit
        pendingTextSelection = pendingViewerPlace?.selectedBytes ?? hexView.selection.range
        if EditorMode.mayLoadText(byteCount: length, limit: activeEditableTextByteLimit) {
            isTextPreflight = true
            controller.showTextLoading()
        } else {
            routeText(.fileTooLarge)
            controller.showText()
        }
        syncTextWithSession()
    }

    private func switchToHex() {
        pendingViewerPlace = nil
        pendingMarkdownLayout = nil
        let bytes = largeText == nil ? selectedBytesInText() : selectedBytesInViewer
        stopViewer()
        markdownLayout = .source
        controller.markdownController?.tearDownPreview()
        mode = .hex
        controller.showHex()
        if let bytes { hexView.select(bytes) }
    }

    func applyPendingTextSelection() {
        guard let bytes = pendingTextSelection, let text = textEditor,
            case .loaded(let loaded) = text.loadState
        else { return }
        pendingTextSelection = nil
        pendingViewerPlace = nil
        let map = loaded.byteMap
        let characters = text.textView.string as NSString
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        func textOffset(_ fileByte: UInt64) -> Int {
            let byte = Int(clamping: max(fileByte, skip) - skip)
            return map.unitOffset(forByte: min(byte, map.byteCount), in: characters)
        }
        let start = textOffset(bytes.lowerBound)
        var end = start
        if !bytes.isEmpty {
            end = textOffset(bytes.upperBound)
            // The end rounded down into a character that holds the last selected byte.
            let endByte = map.byteOffset(forUnit: end, in: characters)
            let selectedEnd = Int(clamping: max(bytes.upperBound, skip) - skip)
            if endByte < selectedEnd, end < characters.length {
                end = characters.rangeOfComposedCharacterSequence(at: end).upperBound
            }
        }
        text.textView.setSelectedRange(NSRange(location: start, length: end - start))
        text.textView.scrollRangeToVisible(text.textView.selectedRange)
    }

    /// The bytes of the selected characters, or nil while the text differs from the
    /// session's bytes, including during input method composition.
    func selectedBytesInText() -> Range<UInt64>? {
        guard let text = textEditor, textRevision == contentRevision,
            !text.textView.hasMarkedText(), case .loaded(let loaded) = text.loadState
        else { return nil }
        let characters = text.textView.string as NSString
        let selection = text.textView.selectedRange
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        func fileByte(_ unit: Int) -> UInt64 {
            skip + UInt64(loaded.byteMap.byteOffset(forUnit: unit, in: characters))
        }
        return fileByte(selection.location)..<fileByte(NSMaxRange(selection))
    }
}
