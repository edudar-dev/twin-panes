import TextEditKit
import TwinPanesCore

/// Text › Encoding (D70, docs/spec/editors.md#editable-text-mode): the bytes are read as another encoding. Nothing
/// in the file changes and no undo step is made.
///
/// The rule with conversions (D-h): a pick applies to the version shown now and is recorded
/// for it, so undo and redo of a conversion show each version in the encoding last chosen
/// for it. A version nobody recorded reads in the encoding of the version before it, or in
/// the pick when the text is decoded again (a reload from disk, a restored tab). Converting
/// to UTF-8 ends the pick: the file is UTF-8 from then on.
extension EditorItem {
    /// The encoding the text view reads the version it shows in, nil before it has loaded.
    public var textEncoding: TextEncoding? {
        if let largeText { return largeText.status.encoding }
        guard case .loaded(let loaded) = textEditor?.loadState else { return nil }
        return loaded.detection.encoding
    }

    /// Whether Text › Encoding applies now: in Text, with the current text loaded, while
    /// nothing else is rewriting or reloading it.
    public var canReadTextAsAnotherEncoding: Bool {
        guard mode.usesTextSurface, textEncoding != nil, textSync == nil, textRewrite == nil else {
            return false
        }
        if largeText != nil { return viewerText?.holdsSameBytes(as: currentVersion) == true }
        return textRevision == contentRevision
    }

    /// Reads the file as `encoding`, or by detection when nil (Automatic), and keeps the
    /// choice with the tab. The selection stays on the same bytes. Does nothing unless
    /// `canReadTextAsAnotherEncoding`. Await `finishTextLoad()` for the new text.
    public func readText(as encoding: TextEncoding?) {
        guard canReadTextAsAnotherEncoding else { return }
        encodingOverride = encoding
        if let largeText {
            controller.cancelSearch()
            controller.clearFindResults()
            // The viewer keeps its own place: one saved here would undo what is scrolled to
            // or selected while the encoding is detected.
            let target = currentVersion
            viewerText = nil
            shownText = nil
            textSync = Task { [weak self] in
                await self?.reinterpretWithoutEditor(target, as: encoding)
            }
            controller.view.window?.invalidateRestorableState()
            return
        }
        pendingTextSelection = selectedBytesInText()
        textSync = Task { [weak self] in await self?.runReinterpretation() }
        controller.view.window?.invalidateRestorableState()
    }

    private func reinterpretWithoutEditor(_ target: ShownText, as encoding: TextEncoding?) async {
        let snapshot = target.snapshot
        let limit = largeText == nil ? activeEditableTextByteLimit : nil
        let detection = await Task.detached {
            try encoding.map { try EncodingDetector.detect(snapshot, as: $0) }
                ?? limit.map { try EncodingDetector.detect(snapshot, limit: $0) }
                ?? EncodingDetector.detectFromSample(snapshot)
        }.result
        guard !Task.isCancelled else {
            textSync = nil
            return
        }
        // A change made during detection found `textSync` set, so nothing else will show
        // it: `runTextSync` does, and the detection of the old bytes no longer matters.
        if target.holdsSameBytes(as: currentVersion) {
            switch detection {
            case .success(let detection):
                recordedEncodings.record(target.snapshot.tree, as: detection, in: target.buffer)
            case .failure(let error):
                textSync = nil
                host?.showStatus("Couldn't read: \(error.localizedDescription)")
                return
            }
        } else if target.buffer.history != session.buffer.history {
            // The viewer still shows the replaced file, whose selection `runTextSync`
            // must not carry into the new one.
            viewerText = target
        }
        guard mode.usesTextSurface else {
            textSync = nil
            return
        }
        await runTextSync()
    }

    private func runReinterpretation() async {
        defer { textSync = nil }
        guard let text = controller.textController else {
            // A peer took the cached surface before this task started. Record the
            // new choice before syncing so an earlier pick cannot override it.
            return await reinterpretWithoutEditor(currentVersion, as: encodingOverride)
        }
        let revision = contentRevision
        let target = currentVersion
        host?.showStatus(Self.loadingNotice)
        await loadText(text, target.snapshot)
        shownText = target
        textRevision = revision
        if case .loaded(let loaded) = text.loadState, target.snapshot.length > 0 {
            recordedEncodings.record(target.snapshot.tree, as: loaded.detection, in: target.buffer)
        }
        await runTextSync()
    }

    /// Decodes the whole of `snapshot`: in the pick if there is one, else by detection.
    func loadText(_ text: TextModeViewController, _ snapshot: EditSnapshot) async {
        if let encodingOverride {
            await text.load(snapshot, readAs: encodingOverride)
        } else {
            await text.load(snapshot)
        }
    }
}
