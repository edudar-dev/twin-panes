import AppKit
import TwinPanesCore

/// What Find remembers in the text mode: the match it selected last and the last Find All.
/// Ranges are UTF-16 offsets into the shown text.
struct TextFindState {
    var lastMatch: Range<Int>?
    var all: (query: FindBarView.TextQuery, result: TextSearch.AllMatches)?
}

/// Find in the text mode (docs/spec/editors.md#in-file-find-and-replace): `TextSearch` over a copy of the shown
/// text on `Searcher`'s pool, with the same bar, cancellation and stale-result rules as
/// the hex search.
extension HexEditorViewController {
    /// The longest selection ⌘E puts in the field.
    private static let maxSelectionForFindCharacters = 1_000

    /// The bar follows the mode: its options change and the other mode's results go.
    func syncFindBarMode() {
        if isSearching { cancelSearch() }
        clearFindResults()
        builtFindBar?.show("")
        findSurface = FindBarView.Surface(
            isText: item?.mode.usesTextSurface == true,
            isLargeText: item?.mode.usesTextSurface == true && item?.largeText != nil,
            isMarkdownPreview: item?.isMarkdownPreviewOnly == true)
    }

    func findInMarkdownPreview(_ direction: Searcher.Direction) {
        findNote = nil
        let pattern = findBar.field.stringValue
        guard !pattern.isEmpty else { return editorFind(nil) }
        guard let preview = markdownController?.previewView else { return }
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let ignoresCase = findBar.ignoreCase.state == .on
        searchTask = Task { [weak self, weak preview] in
            guard let self, let preview else { return }
            let found = await preview.find(
                pattern, backwards: direction == .backward, ignoresCase: ignoresCase)
            guard !Task.isCancelled, self.searchGeneration == generation else { return }
            self.searchTask = nil
            if found {
                self.reportFind("Found")
            } else {
                self.reportFind("Not found")
                NSSound.beep()
            }
            self.onSearchFinished?()
        }
    }

    func useTextSelectionForFind() {
        guard let text = textController else { return }
        let selected = text.selectedUnits
        let characters = text.shownText as NSString
        guard !selected.isEmpty, selected.upperBound <= characters.length else {
            return NSSound.beep()
        }
        let capped =
            selected
            .lowerBound..<min(
                selected.upperBound, selected.lowerBound + Self.maxSelectionForFindCharacters)
        let selection = characters.substring(
            with: NSRange(location: capped.lowerBound, length: capped.count))
        findBar.field.stringValue =
            findBar.textOptions.isRegularExpression
            ? NSRegularExpression.escapedPattern(for: selection) : selection
        patternChanged()
        findBar.isHidden = false
        applyVisibility()
    }

    /// The search the bar describes, or nil after reporting why it can't run.
    func currentTextSearch() -> (query: FindBarView.TextQuery, search: TextSearch)? {
        let query = findBar.textQuery()
        do {
            return (query, try TextSearch(query.pattern, options: query.options))
        } catch {
            switch error {
            case .empty: break
            case .invalid(let reason):
                findBar.show("Invalid regular expression: \(reason)", isError: true)
            }
            NSSound.beep()
            return nil
        }
    }

    func findInText(_ direction: Searcher.Direction) {
        findNote = nil
        guard let text = textController, !findBar.field.stringValue.isEmpty else {
            return editorFind(nil)
        }
        guard let (query, search) = currentTextSearch() else { return }
        let selected = text.selectedUnits
        if let all = textFind.all, all.query == query, !all.result.isTruncated {
            return stepText(through: all.result.ranges, direction, from: selected)
        }
        let shown = text.shownText
        run { token, _ in
            try search.next(after: selected, in: shown, direction: direction, cancellation: token)
        } done: { [weak self] match, stale in
            guard let self else { return }
            guard let match else {
                self.reportFind(stale ? "Not found (before edit)" : "Not found")
                return NSSound.beep()
            }
            if stale { return self.reportFind("Found before edit; search again") }
            self.selectText(match.range)
            let wrap = direction == .forward ? " (wrapped to the start)" : " (wrapped to the end)"
            self.reportFind("Found\(match.wrapped ? wrap : "")")
        }
    }

    func findAllInText() {
        guard let text = textController, !findBar.field.stringValue.isEmpty else {
            return editorFind(nil)
        }
        if findBar.isHidden {
            findBar.isHidden = false
            applyVisibility()
        }
        guard let (query, search) = currentTextSearch() else { return }
        let shown = text.shownText
        run { token, _ in
            try search.all(in: shown, cancellation: token)
        } done: { [weak self] result, stale in
            guard let self else { return }
            if stale {
                return self.showStaleFindAll(
                    count: result.ranges.count, isTruncated: result.isTruncated)
            }
            self.textFind.all = (query, result)
            text.highlight(result.ranges)
            guard !result.ranges.isEmpty else {
                self.findBar.show("Not found")
                return NSSound.beep()
            }
            if result.isTruncated { self.showTruncatedFindAll(count: result.ranges.count) }
            let cursor = text.selectedUnits.lowerBound
            self.stepText(
                through: result.ranges, .forward, from: cursor..<cursor,
                quiet: result.isTruncated)
        }
    }

    /// Moves to the next or previous range in `ranges` (sorted) relative to `selected`.
    private func stepText(
        through ranges: [Range<Int>], _ direction: Searcher.Direction,
        from selected: Range<Int>, quiet: Bool = false
    ) {
        guard
            let index = FindStepper.index(
                in: ranges, direction, selected: selected, lastMatch: textFind.lastMatch)
        else {
            findBar.show("Not found")
            return NSSound.beep()
        }
        selectText(ranges[index])
        if !quiet { findBar.show("\((index + 1).formatted()) of \(ranges.count.formatted())") }
    }

    private func selectText(_ units: Range<Int>) {
        textFind.lastMatch = units
        textController?.select(units: units)
    }
}
