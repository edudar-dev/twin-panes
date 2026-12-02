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
}

/// Changes of the session reach the text view as a window of the file (docs/plans/M9a.md,
/// D-e): the text is decoded again over the lines that changed, not over the whole file.
extension EditorItem {
    static let loadingNotice = "Loading…"
    static let tooLargeNotice = "Too large for text editing"

    /// Starts bringing the text view up to date with the session unless that is under way,
    /// or the text is current already. One task serializes the work: it compares what the
    /// view shows with the latest version, and if more changes arrived meanwhile, goes
    /// round again, so changes that come in quick succession end as one diff to the last.
    /// While it runs the view is not editable, so no typing falls between two versions.
    func syncTextWithSession() {
        guard let text = controller.textController, textSync == nil else { return }
        if textRevision == contentRevision, case .loaded = text.loadState {
            applyPendingTextSelection()
            return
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
        defer { textSync = nil }
        repeat {
            guard let text = controller.textController else { return }
            let revision = contentRevision
            let target = currentVersion
            guard EditorMode.mayLoadText(byteCount: target.snapshot.length) else {
                showTooLarge()
                return
            }
            text.canEdit = false
            await bringText(text, to: target)
            shownText = target
            textRevision = revision
        } while textRevision != contentRevision
        controller.textController?.canEdit = canSave
        applyPendingTextSelection()
        updateStatus()
    }

    /// A file that grew past the limit isn't decoded: the tab goes to Hex, and the text
    /// stays as it was, out of date, until the file may be shown again.
    private func showTooLarge() {
        pendingTextSelection = nil
        controller.textController?.canEdit = canSave
        if mode == .text { setMode(.hex) }
        host?.showStatus(Self.tooLargeNotice)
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
            shown.buffer === target.buffer, shown.outsideRewrites == target.outsideRewrites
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
