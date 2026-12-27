import AppKit
import HexViewKit
import TextEditKit
import TwinPanesCore

/// Find in the hex editor (docs/spec/editors.md#in-file-find-and-replace): next/previous with wrap-around and
/// Find All, run by `Searcher` off the main thread with progress and cancel.
extension HexEditorViewController {
    func configure(_ findBar: FindBarView) {
        findBar.onFind = { [weak self] direction in self?.find(direction) }
        findBar.onFindAll = { [weak self] in self?.findAll() }
        findBar.onPatternChange = { [weak self] in self?.patternChanged() }
        findBar.onDone = { [weak self] in self?.finishFind() }
        findBar.onReplace = { [weak self] in self?.editorReplace(nil) }
        findBar.onReplaceAndFind = { [weak self] in self?.editorReplaceAndFind(nil) }
        findBar.onReplaceAll = { [weak self] in self?.editorReplaceAll(nil) }
    }

    var isSearching: Bool { searchTask != nil }

    // MARK: Commands

    @objc func editorFind(_ sender: Any?) {
        findBar.isHidden = false
        applyVisibility()
        view.window?.makeFirstResponder(findBar.field)
        findBar.field.currentEditor()?.selectAll(nil)
    }

    /// ⌥⌘F: the find bar with its replace row.
    @objc func editorShowReplace(_ sender: Any?) {
        guard (item?.largeText == nil || item?.mode.usesTextSurface != true),
            item?.isMarkdownPreviewOnly != true
        else {
            return NSSound.beep()
        }
        findBar.showsReplace = true
        findBar.canReplace = item?.canSave == true
        editorFind(sender)
        joinKeyViewLoop()
    }

    /// Replaces the selection if it is still a match of the pattern, else finds the next
    /// match for the user to see first (docs/spec/editors.md#in-file-find-and-replace).
    @objc func editorReplace(_ sender: Any?) {
        guard item?.mode.usesTextSurface != true else { return replaceInText() }
        switch nextReplaceStep() {
        case .replace(let range, let bytes)?:
            guard replaceMatch(range, with: bytes) else { return }
            if let warning = lengthWarning(replacing: range, with: bytes) {
                findBar.show(warning)
                item?.host?.showStatus(warning)
            }
        case .findFirst?: find(.forward)
        case nil: break
        }
    }

    /// Replace, then find the next match after the replacement.
    @objc func editorReplaceAndFind(_ sender: Any?) {
        guard item?.mode.usesTextSurface != true else { return replaceAndFindInText() }
        switch nextReplaceStep() {
        case .replace(let range, let bytes)?:
            guard replaceMatch(range, with: bytes) else { return }
            let end = range.lowerBound + UInt64(bytes.count)
            find(.forward, from: end..<end)
            // Set after `find` starts, which drops an older note; its report shows this.
            findNote = lengthWarning(replacing: range, with: bytes)
            if let findNote { item?.host?.showStatus(findNote) }
        case .findFirst?: find(.forward)
        case nil: break
        }
    }

    @objc func editorFindNext(_ sender: Any?) { find(.forward) }
    @objc func editorFindPrevious(_ sender: Any?) { find(.backward) }
    @objc func editorFindAll(_ sender: Any?) { findAll() }

    /// Puts the selected bytes in the find bar as hex.
    @objc func editorUseSelectionForFind(_ sender: Any?) {
        if item?.isMarkdownPreviewOnly == true { return NSSound.beep() }
        if item?.mode.usesTextSurface == true {
            if let viewer = item?.largeText {
                let selected = viewer.place.selectedBytes
                guard !selected.isEmpty else { return NSSound.beep() }
                let version = item?.buffer.tree
                let encoding = viewer.status.encoding
                viewer.selectedTextForFind { [weak self, weak viewer] result in
                    guard let self, self.item?.mode.usesTextSurface == true,
                        self.item?.largeText === viewer,
                        viewer?.place.selectedBytes == selected,
                        viewer?.status.encoding == encoding,
                        version.map({ self.item?.buffer.tree.isSameVersion(as: $0) == true })
                            == true
                    else {
                        return
                    }
                    switch result {
                    case .success(let text):
                        self.findBar.field.stringValue = text
                        self.findBar.onPatternChange?()
                        self.findBar.isHidden = false
                        self.applyVisibility()
                    case .failure(let error): self.findBar.show("\(error)", isError: true)
                    }
                }
                return
            }
            return useTextSelectionForFind()
        }
        let range = hexView.selection.range
        let limit = range.lowerBound + UInt64(SearchPattern.maxLength)
        let capped = range.lowerBound..<min(range.upperBound, limit)
        guard let item, let bytes = try? item.read(capped) else { return NSSound.beep() }
        findBar.kind = .hex
        findBar.field.stringValue = HexCopy.string(bytes, as: .hex)
        patternChanged()
        findBar.isHidden = false
        applyVisibility()
    }

    /// Esc in the find bar: stops a running search, else closes the bar.
    @objc func editorCloseFind(_ sender: Any?) {
        if isSearching { return cancelSearch() }
        finishFind()
    }

    /// Done: stops a running search too, so no results outlive the closed bar.
    func finishFind() {
        if isSearching { cancelSearch() }
        closeFindBar()
        clearFindResults()
        view.window?.makeFirstResponder(item?.preferredFirstResponder ?? hexView)
    }

    func closeFindBar() {
        builtFindBar?.isHidden = true
        builtFindBar?.showsReplace = false
        applyVisibility()
    }

    // MARK: Searching

    func currentPattern() -> SearchPattern? {
        do {
            return try findBar.pattern()
        } catch {
            findBar.show("\(error)", isError: true)
            NSSound.beep()
            return nil
        }
    }

    /// Finds from `selected` (the view's selection by default) in `direction`.
    func find(_ direction: Searcher.Direction, from selected: Range<UInt64>? = nil) {
        if item?.isMarkdownPreviewOnly == true {
            return findInMarkdownPreview(direction)
        }
        if item?.mode.usesTextSurface == true {
            if item?.largeText != nil { return findInLargeText(direction) }
            return findInText(direction)
        }
        findNote = nil
        guard !findBar.field.stringValue.isEmpty else { return editorFind(nil) }
        guard let pattern = currentPattern() else { return }
        let selected = selected ?? hexView.selection.range
        if let all = allMatches, all.pattern == pattern, !all.result.isTruncated {
            return step(through: all.result.ranges, direction, from: selected)
        }
        let from = FindStepper.searchStart(direction, selected: selected, lastMatch: lastMatch)
        guard let source = searchSource else { return }
        let searcher = Searcher(source: source)
        run { token, progress in
            try searcher.next(
                pattern, from: from, direction: direction, cancellation: token, progress: progress)
        } done: { [weak self] match, stale in
            guard let self else { return }
            guard let match else {
                self.reportFind(stale ? "Not found (before edit)" : "Not found")
                return NSSound.beep()
            }
            if stale {
                self.reportFind(
                    "Found at \(EditorItem.hex(match.range.lowerBound)) before edit; search again"
                )
                return
            }
            self.select(match.range)
            let wrap = direction == .forward ? " (wrapped to the start)" : " (wrapped to the end)"
            self.reportFind(
                "Found at \(EditorItem.hex(match.range.lowerBound))\(match.wrapped ? wrap : "")")
        }
    }

    func findAll() {
        if item?.isMarkdownPreviewOnly == true { return NSSound.beep() }
        if item?.mode.usesTextSurface == true {
            if item?.largeText != nil { return findAllInLargeText() }
            return findAllInText()
        }
        guard !findBar.field.stringValue.isEmpty else { return editorFind(nil) }
        if findBar.isHidden {
            findBar.isHidden = false
            applyVisibility()
        }
        guard let pattern = currentPattern(), let source = searchSource else { return }
        let searcher = Searcher(source: source)
        run { token, progress in
            try searcher.all(pattern, cancellation: token, progress: progress)
        } done: { [weak self] result, stale in
            guard let self else { return }
            if stale {
                return self.showStaleFindAll(
                    count: result.ranges.count, isTruncated: result.isTruncated)
            }
            self.allMatches = (pattern, result)
            self.hexView.highlights = result.ranges
            guard !result.ranges.isEmpty else {
                self.findBar.show("Not found")
                return NSSound.beep()
            }
            if result.isTruncated { self.showTruncatedFindAll(count: result.ranges.count) }
            let cursor = self.hexView.selection.range.lowerBound
            self.step(
                through: result.ranges, .forward, from: cursor..<cursor, quiet: result.isTruncated)
        }
    }

    func showStaleFindAll(count: Int, isTruncated: Bool) {
        let suffix = isTruncated ? "+" : ""
        let noun = count == 1 && !isTruncated ? "match" : "matches"
        findBar.show(
            count == 0
                ? "Not found (before edit)"
                : "\(count.formatted())\(suffix) \(noun) before edit; search again")
    }

    func showTruncatedFindAll(count: Int) {
        findBar.show(
            "More than \(count.formatted()) matches; the first \(count.formatted()) are highlighted"
        )
    }

    func reportFind(_ finding: String) {
        let message = findNote.map { "\($0) · \(finding)" } ?? finding
        findNote = nil
        builtFindBar?.show(message)
        if !isFindBarShown { item?.host?.showStatus(message) }
    }

    /// Moves to the next or previous range in `ranges` (sorted) relative to `selected`.
    func step(
        through ranges: [Range<UInt64>], _ direction: Searcher.Direction,
        from selected: Range<UInt64>, quiet: Bool = false
    ) {
        guard
            let index = FindStepper.index(
                in: ranges, direction, selected: selected, lastMatch: lastMatch)
        else {
            findBar.show("Not found")
            return NSSound.beep()
        }
        select(ranges[index])
        if !quiet { findBar.show("\((index + 1).formatted()) of \(ranges.count.formatted())") }
    }

    // MARK: Replacing

    private enum ReplaceStep {
        case replace(Range<UInt64>, Data)
        case findFirst
    }

    /// What Replace does now: replace the selection when it is still exactly a match of
    /// the pattern (read back to check), else find a match first. Nil, reported in the
    /// bar, when the pattern or the replacement doesn't parse or the selection can't be
    /// read.
    private func nextReplaceStep() -> ReplaceStep? {
        guard let item, !findBar.field.stringValue.isEmpty else {
            editorShowReplace(nil)
            return nil
        }
        guard let pattern = currentPattern() else { return nil }
        let bytes: Data
        let selected = hexView.selection.range
        let current: Data
        do {
            bytes = try findBar.replacement()
            guard selected.count == UInt64(pattern.count) else { return .findFirst }
            current = try item.read(selected)
        } catch {
            findBar.show("\(error)", isError: true)
            NSSound.beep()
            return nil
        }
        let isMatch = zip(pattern.elements, current).allSatisfy {
            $1 == $0.byte || $1 == $0.alternative
        }
        return isMatch ? .replace(selected, bytes) : .findFirst
    }

    /// Replaces `range` with `bytes` as one undo step and selects the replacement; false
    /// when the session refused (the item reports why).
    private func replaceMatch(_ range: Range<UInt64>, with bytes: Data) -> Bool {
        let replaced = range.lowerBound..<range.lowerBound + UInt64(bytes.count)
        guard let item, item.replace(range, with: bytes, selecting: replaced) else {
            return false
        }
        hexView.select(replaced)
        return true
    }

    /// Overwrite mode never changes the file's length on its own, so a Replace that did
    /// says so (docs/spec/editors.md#in-file-find-and-replace).
    func lengthWarning(replacing range: Range<UInt64>, with bytes: Data) -> String? {
        guard item?.isInsertMode == false, range.count != bytes.count else { return nil }
        return "Replaced; the file's length changed (\(range.count) → \(bytes.count) bytes)"
    }

    private func select(_ range: Range<UInt64>) {
        lastMatch = range
        if item?.mode.usesTextSurface == true, let viewer = item?.largeText {
            viewer.selectSearchMatch(range)
        } else {
            hexView.select(range)
        }
    }

    func patternChanged() {
        cancelSearch()
        clearFindResults()
        builtFindBar?.show("")
    }

    func cancelSearch() {
        guard let task = searchTask else { return }
        task.cancel()
        searchTask = nil
        searchGeneration += 1
        builtFindBar?.setProgress(nil)
        builtFindBar?.show("Cancelled")
        onSearchFinished?()
    }

    static let editedDuringSearch =
        "The file was edited during the search; the results are from before"

    /// Runs `work` on the search queue, showing progress in the bar, then calls `done`
    /// on the main actor unless the search was cancelled or replaced meanwhile. When the
    /// file changed meanwhile, `staleStatus` follows `done` in the status line; nil leaves
    /// it to `done` to say.
    func run<T: Sendable>(
        staleStatus: String? = HexEditorViewController.editedDuringSearch,
        _ work: @escaping @Sendable (SearchCancellation, @escaping Searcher.Progress) throws -> T,
        done: @escaping @MainActor (T, Bool) -> Void
    ) {
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let version = item?.buffer.tree
        findBar.show("Searching…")
        findBar.setProgress(0)
        let progress: Searcher.Progress = { [weak self] scanned, total in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.searchGeneration == generation, self.isSearching else {
                        return
                    }
                    self.findBar.setProgress(Double(scanned) / Double(max(total, 1)))
                }
            }
        }
        searchTask = Task { [weak self] in
            let result: Result<T, any Error>
            do {
                result = .success(try await Searcher.run { token in try work(token, progress) })
            } catch {
                result = .failure(error)
            }
            guard let self, self.searchGeneration == generation else { return }
            self.searchTask = nil
            self.findBar.setProgress(nil)
            let stale =
                version.map { self.item?.buffer.tree.isSameVersion(as: $0) == false } ?? false
            switch result {
            case .success(let value):
                done(value, stale)
                if stale, let staleStatus { self.item?.host?.showStatus(staleStatus) }
            case .failure(is CancellationError): self.findBar.show("Cancelled")
            case .failure(let error): self.findBar.show("Search failed: \(error)", isError: true)
            }
            self.onSearchFinished?()
        }
    }
}
