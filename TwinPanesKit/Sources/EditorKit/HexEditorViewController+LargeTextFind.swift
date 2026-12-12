import AppKit
import TextEditKit
import TwinPanesCore

extension HexEditorViewController {
    private func largeTextSearch() -> (SearchPattern, Searcher)? {
        guard let viewer = item?.largeText, let encoding = viewer.status.encoding,
            let start = viewer.textStart, let source = searchSource
        else { return nil }
        do {
            let pattern = try SearchPattern.text(
                findBar.field.stringValue, encoding: encoding,
                ignoringCase: findBar.ignoreCase.state == .on)
            let utf16 = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
            return (
                pattern, Searcher(source: source, alignment: utf16 ? 2 : 1, alignmentOffset: start)
            )
        } catch {
            findBar.show("\(error)", isError: true)
            NSSound.beep()
            return nil
        }
    }

    func findAllInLargeText() {
        guard let viewer = item?.largeText else { return }
        guard !findBar.field.stringValue.isEmpty else { return editorFind(nil) }
        if findBar.isHidden {
            findBar.isHidden = false
            applyVisibility()
        }
        guard let (pattern, searcher) = largeTextSearch() else { return }
        run { token, progress in
            try searcher.all(pattern, cancellation: token, progress: progress)
        } done: { [weak self, weak viewer] result, stale in
            guard let self, let viewer else { return }
            if stale {
                return self.showStaleFindAll(
                    count: result.ranges.count, isTruncated: result.isTruncated)
            }
            self.allMatches = (pattern, result)
            viewer.highlight(result.ranges)
            guard !result.ranges.isEmpty else { return self.findBar.show("Not found") }
            if result.isTruncated { self.showTruncatedFindAll(count: result.ranges.count) }
            let cursor = viewer.place.selectedBytes.lowerBound
            self.step(
                through: result.ranges, .forward, from: cursor..<cursor,
                quiet: result.isTruncated)
        }
    }

    func findInLargeText(_ direction: Searcher.Direction) {
        guard let viewer = item?.largeText else { return }
        guard !findBar.field.stringValue.isEmpty else { return editorFind(nil) }
        guard let (pattern, searcher) = largeTextSearch() else { return }
        let selected = viewer.place.selectedBytes
        if let all = allMatches, all.pattern == pattern, !all.result.isTruncated {
            return step(through: all.result.ranges, direction, from: selected)
        }
        let from = FindStepper.searchStart(direction, selected: selected, lastMatch: lastMatch)
        run { token, progress in
            try searcher.next(
                pattern, from: from, direction: direction, cancellation: token, progress: progress)
        } done: { [weak self, weak viewer] match, stale in
            guard let self, let viewer else { return }
            guard let match else {
                self.reportFind(stale ? "Not found (before edit)" : "Not found")
                return
            }
            guard !stale else { return self.reportFind("Found before edit; search again") }
            self.lastMatch = match.range
            viewer.place = LargeTextPlace(
                selectedBytes: match.range, topByte: match.range.lowerBound)
            let wrap = direction == .forward ? " (wrapped to the start)" : " (wrapped to the end)"
            self.reportFind("Found\(match.wrapped ? wrap : "")")
        }
    }
}
