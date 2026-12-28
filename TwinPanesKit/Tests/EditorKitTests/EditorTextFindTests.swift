import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Find in the text mode (docs/spec/editors.md#in-file-find-and-replace): the bar's options, the selection in the
/// text view, Find All's highlights and what drops them.
@MainActor
@Suite(.serialized) struct EditorTextFindTests {
    static let sample = "One fish, two fish.\nRed fish\nBLUE FISH\nfishing"

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextFindTests-\(UUID().uuidString).txt")

    func makeItem(_ bytes: Data = Data(sample.utf8)) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        _ = item.controller.view
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    func search(
        _ item: EditorItem, _ text: String, options: TextSearch.Options = .init(),
        _ run: (HexEditorViewController) -> Void
    ) async {
        let controller = item.controller
        controller.findBar.field.stringValue = text
        controller.findBar.textOptions = options
        run(controller)
        guard controller.isSearching else { return }
        let finished = AsyncSignal()
        controller.onSearchFinished = { finished.signal() }
        defer { controller.onSearchFinished = nil }
        await finished.wait()
    }

    func selected(_ item: EditorItem) -> String? {
        guard let view = item.textView else { return nil }
        return (view.string as NSString).substring(with: view.selectedRange())
    }

    func status(_ item: EditorItem) -> String { item.controller.findBar.statusLabel.stringValue }

    @Test func findNextSelectsTheMatchInTheTextView() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.find(.forward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 4, length: 4))
        await search(item, "fish") { $0.find(.forward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 14, length: 4))
    }

    @Test func findNextWrapsToTheStartAndSaysSo() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.textView?.setSelectedRange(NSRange(location: 40, length: 0))
        await search(item, "One") { $0.find(.forward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 0, length: 3))
        #expect(status(item).contains("wrapped to the start"))
    }

    @Test func findPreviousSelectsTheMatchBeforeTheSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.textView?.setSelectedRange(NSRange(location: 14, length: 0))
        await search(item, "fish") { $0.find(.backward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 4, length: 4))
    }

    @Test func ignoreCaseMatchesOtherCases() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "blue fish") { $0.find(.forward) }
        #expect(status(item) == "Not found")
        await search(item, "blue fish", options: .init(ignoresCase: true)) { $0.find(.forward) }
        #expect(selected(item) == "BLUE FISH")
    }

    @Test func wholeWordSkipsMatchesInsideOtherWords() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.textView?.setSelectedRange(NSRange(location: 36, length: 0))
        await search(item, "fish", options: .init(matchesWholeWords: true)) { $0.find(.forward) }
        #expect(item.textView?.selectedRange().location == 4)
        #expect(status(item).contains("wrapped"))
    }

    @Test func regularExpressionMatchesAPattern() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "t[a-z]o", options: .init(isRegularExpression: true)) {
            $0.find(.forward)
        }
        #expect(selected(item) == "two")
    }

    @Test func aRegexThatMatchesEmptyTextStepsPastEachEmptyMatch() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let options = TextSearch.Options(isRegularExpression: true)
        await search(item, "^", options: options) { $0.find(.forward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 20, length: 0))
        await search(item, "^", options: options) { $0.find(.forward) }
        #expect(item.textView?.selectedRange() == NSRange(location: 29, length: 0))
    }

    @Test func anInvalidRegexShowsAnErrorInTheBar() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "(", options: .init(isRegularExpression: true)) { $0.find(.forward) }
        #expect(status(item).hasPrefix("Invalid regular expression"))
        #expect(item.textView?.selectedRange() == NSRange(location: 0, length: 0))
    }

    @Test func findAllCountsAndHighlightsEveryMatch() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        #expect(status(item) == "1 of 4")
        #expect(item.controller.textController?.highlightedUnits.count == 4)
        await search(item, "fish") { $0.find(.forward) }
        #expect(status(item) == "2 of 4")
    }

    @Test func doneAfterFindAllClearsTheHighlightsAndHidesTheBar() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        #expect(item.controller.textController?.highlightedUnits.count == 4)
        item.controller.findBar.isHidden = false
        item.controller.findBar.onDone?()
        #expect(item.controller.textController?.highlightedUnits.isEmpty == true)
        #expect(item.controller.findBar.isHidden)
    }

    @Test func doneWhileASearchRunsStopsItAndClearsTheHighlights() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        let controller = item.controller
        #expect(controller.textController?.highlightedUnits.count == 4)
        controller.findBar.isHidden = false
        controller.findAll()
        #expect(controller.isSearching)
        controller.findBar.onDone?()
        #expect(!controller.isSearching)
        #expect(controller.textController?.highlightedUnits.isEmpty == true)
        #expect(controller.findBar.isHidden)
    }

    @Test func escapeWhileASearchRunsOnlyStopsIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        let controller = item.controller
        controller.findBar.isHidden = false
        controller.findAll()
        #expect(controller.isSearching)
        controller.editorCloseFind(nil)
        #expect(!controller.isSearching)
        #expect(!controller.findBar.isHidden)
    }

    @Test func anEditDropsFindAllsHighlights() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        item.textView?.setSelectedRange(NSRange(location: 0, length: 0))
        item.textView?.insertText("X", replacementRange: NSRange(location: 0, length: 0))
        #expect(item.controller.textController?.highlightedUnits.isEmpty == true)
        #expect(item.controller.textFind.all == nil)
    }

    @Test func changingTheFieldDropsTheHighlights() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        item.controller.findBar.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification))
        #expect(item.controller.textController?.highlightedUnits.isEmpty == true)
    }

    @Test func switchingModesKeepsTheFieldAndDropsResults() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await search(item, "fish") { $0.findAll() }
        item.setMode(.hex)
        #expect(item.controller.findBar.field.stringValue == "fish")
        #expect(item.controller.textController?.highlightedUnits.isEmpty == true)
        #expect(item.controller.textFind.all == nil)
        #expect(!item.controller.findBar.isTextMode)
    }

    @Test func findBarControls() throws {
        let bar = FindBarView(frame: .zero)
        let replacement = bar.replaceField
        #expect(replacement.placeholderString == "Replace")
        #expect(replacement.searchMenuTemplate == nil)
        let cell = try #require(replacement.cell as? NSSearchFieldCell)
        #expect(cell.searchButtonCell?.image?.accessibilityDescription == "Replace")
        let find = try #require(bar.field.cell as? NSSearchFieldCell)
        let icon = try #require(cell.searchButtonCell?.image)
        #expect(icon.size == find.searchButtonCell?.image?.size)
        #expect(cell.cancelButtonCell != nil)
        #expect(bar.options.segmentCount == 1)
        bar.isTextMode = true
        let options = bar.options
        #expect(options.trackingMode == .selectAny)
        #expect(options.segmentCount == 3)
        for (index, title) in ["Ignore Case", "Whole Word", "Regular Expression"].enumerated() {
            let image = try #require(options.image(forSegment: index))
            #expect(image.isTemplate)
            #expect(image.size == options.image(forSegment: 0)?.size)
            #expect(options.width(forSegment: index) == options.width(forSegment: 0))
            #expect(options.toolTip(forSegment: index) == title)
            options.setSelected(true, forSegment: index)
        }
        let all = TextSearch.Options(
            ignoresCase: true, matchesWholeWords: true, isRegularExpression: true)
        #expect(bar.textOptions == all)
        bar.isMarkdownPreviewMode = true
        #expect(options.segmentCount == 1)
        options.setSelected(false, forSegment: 0)
        bar.isMarkdownPreviewMode = false
        #expect(bar.textOptions == .init(matchesWholeWords: true, isRegularExpression: true))
    }

    @Test func eachModeKeepsItsOwnOptions() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let bar = item.controller.findBar
        bar.textOptions = .init(
            ignoresCase: false, matchesWholeWords: true, isRegularExpression: true)
        item.setMode(.hex)
        bar.kind = .hex
        bar.ignoresCase = true
        item.setMode(.text)
        #expect(
            bar.textOptions
                == .init(ignoresCase: false, matchesWholeWords: true, isRegularExpression: true))
        item.setMode(.hex)
        #expect(bar.kind == .hex)
        #expect(bar.ignoresCase)

        bar.ignoresCase = false
        item.setMode(.text)
        bar.ignoresCase = true
        item.setMode(.hex)
        #expect(!bar.ignoresCase)
        item.setMode(.text)
        #expect(bar.ignoresCase)
    }

    @Test func useSelectionForFindPutsTheSelectedTextInTheField() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.textView?.setSelectedRange(NSRange(location: 10, length: 3))
        item.controller.editorUseSelectionForFind(nil)
        #expect(item.controller.findBar.field.stringValue == "two")
    }

    @Test func useSelectionForFindEscapesARegularExpression() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.controller.findBar.textOptions = .init(isRegularExpression: true)
        item.textView?.setSelectedRange(NSRange(location: 16, length: 3))
        item.controller.editorUseSelectionForFind(nil)
        #expect(item.controller.findBar.field.stringValue == "sh\\.")
    }

    @Test func positionsCountPlaceholdersAndSurrogatePairsAsShown() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("😀 a".utf8) + Data([0xFF]) + Data(" target".utf8)
        let item = try await makeItem(bytes)
        await search(item, "target") { $0.find(.forward) }
        #expect(selected(item) == "target")
    }
}
