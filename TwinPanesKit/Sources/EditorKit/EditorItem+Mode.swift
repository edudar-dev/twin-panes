import AppKit
import HexViewKit
import TwinPanesCore
import UniformTypeIdentifiers

/// Switching between the text and hex views of one session (docs/plans/M9a.md, D-f).
extension EditorItem {
    /// Shows `newMode`, keeping the session, its undo history and dirty state, and
    /// carrying the selection across.
    public func setMode(_ newMode: EditorMode) {
        guard newMode != mode else { return }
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
        updateStatus()
    }

    /// Picks the mode a newly opened tab starts in (D-f). Call once, right after creating
    /// a tab that isn't a restored one.
    public func openInDefaultMode() {
        guard mode == .hex, defaultModeLoad == nil, isTextType,
            EditorMode.mayLoadText(byteCount: length)
        else { return }
        _ = controller.view
        let text = controller.prepareText()
        let switchesAtStart = modeSwitchCount
        let revisionAtStart = contentRevision
        textRevision = revisionAtStart
        let opened = currentVersion
        let load = Task { [weak self, weak text] in
            guard let self, let text else { return }
            await text.load(opened.snapshot)
            // A tab the user switched or edited meanwhile stays as they left it.
            guard modeSwitchCount == switchesAtStart, contentRevision == revisionAtStart,
                case .loaded(let loaded) = text.loadState,
                EditorMode.defaultMode(
                    isTextType: true, byteCount: length,
                    longestLineByteCount: loaded.longestLineByteCount) == .text
            else { return }
            shownText = opened
            setMode(.text)
        }
        defaultModeLoad = load
        textLoad = load
    }

    /// Whether the file's name says it holds text (D-f). Files without a known type
    /// aren't assumed to.
    var isTextType: Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .text) ?? false
    }

    /// The text view, once Text has been shown.
    public var textView: NSTextView? { textEditor?.textView }

    /// Returns once the text view shows the session's current text.
    public func finishTextLoad() async {
        await defaultModeLoad?.value
        await textRewrite?.value
        await textLoad?.value
        await textSync?.value
    }

    private func switchToText() {
        pendingTextSelection = hexView.selection.range
        routeText()
        mode = .text
        controller.showText()
        syncTextWithSession()
    }

    private func switchToHex() {
        let bytes = largeText == nil ? selectedBytesInText() : selectedBytesInViewer
        stopViewer()
        mode = .hex
        controller.showHex()
        if let bytes { hexView.select(bytes) }
    }

    func applyPendingTextSelection() {
        guard let bytes = pendingTextSelection, let text = textEditor,
            case .loaded(let loaded) = text.loadState
        else { return }
        pendingTextSelection = nil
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

    /// The bytes of the characters the text view selects, or nil while it doesn't show
    /// the session's current text (its map would describe other bytes).
    func selectedBytesInText() -> Range<UInt64>? {
        guard let text = textEditor, textRevision == contentRevision,
            case .loaded(let loaded) = text.loadState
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
