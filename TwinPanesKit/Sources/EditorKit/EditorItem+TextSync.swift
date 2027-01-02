import AppKit
import TextEditKit
import TwinPanesCore

/// A version of the file as the text view shows it.
struct ShownText {
    let snapshot: EditSnapshot
    /// Tells a reload from disk, which replaces the session's buffer and so its original
    /// source, from edits, undo and redo: a diff by source and offset only holds within
    /// one buffer.
    let buffer: EditBuffer
    /// `EditorItem.outsideRewrites` when shown: the same tree of a file read live holds
    /// other bytes after another app wrote into it, which no diff of trees can find.
    let outsideRewrites: Int

    func holdsSameBytes(as other: ShownText) -> Bool {
        buffer === other.buffer && outsideRewrites == other.outsideRewrites
            && snapshot.tree.isSameVersion(as: other.snapshot.tree)
    }
}

/// Changes of the session reach the text view as a window of the file (D71, docs/spec/editors.md#editable-text-mode): the text is decoded again over the lines that changed, not over the whole file.
extension EditorItem {
    static let loadingNotice = "Loading…"
    private nonisolated static let lineScanQueue = DispatchQueue(
        label: "TwinPanes.EditorItem.lineScan", qos: .userInitiated)

    /// Starts bringing what shows the text up to date with the session, unless it is
    /// current or that is under way. The viewer takes a new version at once. For the
    /// editable view one task serializes the work: it compares what the view shows with
    /// the latest version, and if more changes arrived meanwhile, goes round again, so
    /// changes that come in quick succession end as one diff to the last. While it runs
    /// the view is not editable, so no typing falls between two versions.
    func syncTextWithSession() {
        enforceMarkdownBudget()
        guard textSync == nil else { return }
        if !EditorMode.mayLoadText(byteCount: length, limit: activeEditableTextByteLimit) {
            routeText(.fileTooLarge)
            return showInViewer(currentVersion)
        }
        textSync = Task { [weak self] in await self?.runTextSync() }
    }

    /// Records that the text view shows the session's current version, after an edit it
    /// made itself or a change that left the bytes alone.
    func markTextShown() {
        textRevision = contentRevision
        shownText = currentVersion
    }

    /// The session's version now, as the text view would show it.
    var currentVersion: ShownText {
        ShownText(snapshot: snapshot, buffer: session.buffer, outsideRewrites: outsideRewrites)
    }

    func runTextSync() async {
        var readFailure: String?
        defer {
            textSync = nil
            if mode.usesTextSurface && !Task.isCancelled {
                updateStatus()
                if let readFailure { host?.showStatus(readFailure) }
            }
        }
        repeat {
            let revision = contentRevision
            let target = currentVersion
            enforceMarkdownBudget()
            let limit = activeEditableTextByteLimit
            if !EditorMode.mayLoadText(byteCount: target.snapshot.length, limit: limit) {
                routeText(.fileTooLarge)
                return showInViewer(target)
            }
            let recorded = recordedEncodings.detection(of: target.snapshot.tree, in: target.buffer)
            let encoding = recorded?.encoding ?? encodingOverride
            let reason: LargeTextReadOnlyReason?
            do {
                reason = try await Self.textReason(
                    target.snapshot, encoding: encoding, detectionLimit: limit)
            } catch {
                guard mode.usesTextSurface, !Task.isCancelled else { return }
                if revision != contentRevision { continue }
                readFailure = "Couldn't read: \(error.localizedDescription)"
                return
            }
            guard mode.usesTextSurface, !Task.isCancelled else { return }
            if revision != contentRevision { continue }
            // Another encoding can make the file editable: the editor takes the viewer's
            // selection as it is now. One in a file since replaced says nothing of this one,
            // and would pull a followed text from its end.
            if reason == nil, pendingTextSelection == nil,
                viewerText == nil || viewerText?.buffer.history == target.buffer.history
            {
                pendingTextSelection = largeText?.place.selectedBytes
            }
            routeText(reason)
            if largeText != nil { return showInViewer(target) }
            let text = controller.prepareText()
            // A replaced file is followed from its end; an appended one, only from there.
            text.followsEnd = isFollowing
            let isSameFile = shownText?.buffer.history == target.buffer.history
            let followsEnd = isFollowing && (!isSameFile || text.staysAtEnd)
            let keptLine = isFollowing && !followsEnd ? text.topVisibleLine : nil
            // Only what a followed file gained is new, not what was typed or reloaded.
            let appendedFrom =
                // An undo keeps the buffer; an append brings a new one.
                isSameFile && isFollowing && !session.isDirty
                    && shownText?.buffer !== target.buffer
                    && target.snapshot.length > (shownText?.snapshot.length ?? .max)
                ? text.textLength : nil
            await bringText(text, to: target)
            guard mode.usesTextSurface, !Task.isCancelled else { return }
            // Another tab may have taken Text and handed it back during the decode.
            // A detached controller cannot satisfy the new surface's pending load.
            if text !== controller.textController {
                textRevision = nil
                continue
            }
            if let appendedFrom {
                text.markAppended(from: appendedFrom)
            } else if !isSameFile {
                text.resetNewRows()
            }
            if followsEnd {
                text.scrollToEnd()
            } else if let keptLine, shownText?.buffer.lineage != target.buffer.lineage {
                // Decoded afresh, which starts at the top.
                text.scrollToLine(keptLine)
            }
            shownText = target
            textRevision = revision
        } while textRevision != contentRevision && mode.usesTextSurface
        guard mode.usesTextSurface else { return }
        routeText(nil)
        applyPendingTextSelection()
        if let pending = pendingMarkdownLayout {
            pendingMarkdownLayout = nil
            setMarkdownLayout(canUseMarkdownPreview ? pending : .source)
        } else if isMarkdownType, markdownLayout != .source {
            controller.markdownController?.sourceDidChange()
        }
    }

    /// Picks a surface only after scanning the current version off the main actor.
    private nonisolated static func textReason(
        _ snapshot: EditSnapshot, encoding: TextEncoding?, detectionLimit: UInt64
    ) async throws -> LargeTextReadOnlyReason? {
        try await withCheckedThrowingContinuation { continuation in
            lineScanQueue.async {
                continuation.resume(
                    with: Result {
                        let detection =
                            try encoding.map { try EncodingDetector.detect(snapshot, as: $0) }
                            ?? EncodingDetector.detect(snapshot, limit: detectionLimit)
                        let longest = try TextLineScanner.longestLineUnitCount(
                            of: snapshot, as: detection)
                        return longest > TextModeLimits.lineByteCount ? .lineTooLong : nil
                    })
            }
        }
    }

    func routeText(_ reason: LargeTextReadOnlyReason?) {
        guard reason != viewerReason || isTextPreflight else { return }
        isTextPreflight = false
        if viewerReason != nil && reason == nil { stopViewer() }
        viewerReason = reason
        if reason != nil {
            markdownLayout = .source
            pendingMarkdownLayout = nil
            controller.markdownController?.tearDownPreview()
        }
        if mode.usesTextSurface { controller.showTextSurface() }
    }

    func enforceMarkdownBudget() {
        if length > EditorMode.markdownByteLimit {
            markdownLayout = .source
            pendingMarkdownLayout = nil
            controller.markdownController?.tearDownPreview()
        }
        controller.syncMode()
    }

    private func bringText(_ text: TextModeViewController, to target: ShownText) async {
        switch await plan(for: text, to: target) {
        case .unchanged:
            return
        case .window(let window):
            if await text.apply(window, from: target.snapshot) { return }
        case .decodeAgain:
            break
        }
        host?.showStatus(Self.loadingNotice)
        if let recorded = recordedEncodings.detection(of: target.snapshot.tree, in: target.buffer) {
            await text.load(target.snapshot, as: recorded)
        } else {
            await loadText(text, target.snapshot)
        }
    }

    private enum TextPlan {
        case unchanged
        case window(TextWindow)
        case decodeAgain
    }

    /// Decodes the whole file again when nothing is loaded, the buffer was replaced, another
    /// app wrote into a file read live, the change is too big for a window, or the bytes couldn't be compared (the load then
    /// reports what went wrong). A version a conversion recorded (`recordedEncodings`) is
    /// shown in its recorded encoding, which decodes again when the view reads another.
    /// Any other version keeps the loaded encoding for a window, so it reads as the nearest
    /// version before it that the view showed; a change of the byte order mark decodes
    /// again (`TextTreeDiff`), and a decode of the whole file detects the encoding afresh.
    private func plan(for text: TextModeViewController, to target: ShownText) async -> TextPlan {
        guard case .loaded(let loaded) = text.loadState, let shown = shownText,
            shown.buffer.lineage == target.buffer.lineage,
            shown.outsideRewrites == target.outsideRewrites
        else { return .decodeAgain }
        let recorded = recordedEncodings.detection(of: target.snapshot.tree, in: target.buffer)
        if let recorded, recorded != loaded.detection { return .decodeAgain }
        let diff = TextTreeDiff(
            encoding: loaded.detection.encoding,
            byteOrderMarkLength: loaded.detection.byteOrderMarkLength)
        do {
            switch try await Self.change(diff, from: shown.snapshot, to: target.snapshot) {
            case .none: return .unchanged
            case .window(let window): return .window(window)
            case .decodeAgain: return .decodeAgain
            }
        } catch {
            return .decodeAgain
        }
    }

    private nonisolated static func change(
        _ diff: TextTreeDiff, from old: EditSnapshot, to new: EditSnapshot
    ) async throws -> TextChange {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try diff.change(from: old, to: new) })
            }
        }
    }
}
