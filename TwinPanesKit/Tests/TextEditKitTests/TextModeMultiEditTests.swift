import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Typing over several selections is one multi-range edit for the owner (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeMultiEditTests {
    private static let utf16LittleEndianMark = Data([0xFF, 0xFE])

    let controller = TextModeViewController()
    let recorder = Recorder()

    @MainActor final class Recorder {
        var singleEdits: [TextByteEdit] = []
        var multiEdits: [TextMultiByteEdit] = []
        var refused: [UnencodableCharacter] = []
        var acceptsMultiEdits = true
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.singleEdits.append(edit)
            return true
        }
        controller.onMultiEdit = { [recorder] edit in
            recorder.multiEdits.append(edit)
            return recorder.acceptsMultiEdits
        }
        controller.onRefusedInput = { [recorder] in recorder.refused.append($0) }
    }

    private var textView: NSTextView { controller.textView }
    private var storageText: String { textView.textStorage?.string ?? "" }

    private func load(_ data: Data) async {
        await controller.load(InMemoryFile(data: data))
    }

    /// What AppKit does to apply an edit over several ranges: ask, change the storage from
    /// the last range to the first, then announce it. `insertText` on a multiple selection
    /// asks about its first range only, so the tests drive this path directly.
    private func change(_ ranges: [NSRange], with text: String) {
        let values = ranges.map(NSValue.init(range:))
        guard
            textView.shouldChangeText(
                inRanges: values, replacementStrings: ranges.map { _ in text })
        else { return }
        for range in ranges.reversed() {
            textView.textStorage?.replaceCharacters(in: range, with: text)
        }
        textView.didChangeText()
    }

    private func offer(_ ranges: [NSRange], _ strings: [String]) -> Bool {
        textView.delegate?.textView?(
            textView, shouldChangeTextInRanges: ranges.map(NSValue.init(range:)),
            replacementStrings: strings) ?? true
    }

    private func replacement(_ range: Range<UInt64>, _ text: String) -> RangeReplacement {
        RangeReplacement(range, with: Data(text.utf8))
    }

    @Test func twoCaretsTypingACharacterInUTF8IsOneMultiEdit() async {
        await load(Data("ab\ncd".utf8))
        change([NSRange(location: 1, length: 0), NSRange(location: 4, length: 0)], with: "x")
        #expect(
            recorder.multiEdits == [
                TextMultiByteEdit(
                    replacements: [replacement(1..<1, "x"), replacement(4..<4, "x")],
                    selectionBefore: 1..<1, selectionAfter: 2..<2)
            ])
        #expect(recorder.singleEdits.isEmpty)
        #expect(storageText == "axb\ncxd")
    }

    @Test func twoCaretsTypingACharacterInUTF16CountTheByteOrderMarkAndTwoBytes() async {
        await load(Self.utf16LittleEndianMark + Data("ab\ncd".utf16.flatMap { [UInt8($0), 0] }))
        change([NSRange(location: 1, length: 0), NSRange(location: 4, length: 0)], with: "x")
        let firstCaret: UInt64 = 4
        let secondCaret: UInt64 = 10
        let x = Data([0x78, 0])
        #expect(
            recorder.multiEdits == [
                TextMultiByteEdit(
                    replacements: [
                        RangeReplacement(firstCaret..<firstCaret, with: x),
                        RangeReplacement(secondCaret..<secondCaret, with: x),
                    ], selectionBefore: firstCaret..<firstCaret,
                    selectionAfter: firstCaret + 2..<firstCaret + 2)
            ])
    }

    @Test func replacingSeveralSelectionsMapsEachToItsBytes() async {
        await load(Data("héllo wörld".utf8))
        change([NSRange(location: 1, length: 1), NSRange(location: 7, length: 1)], with: "Z")
        let firstSelection: Range<UInt64> = 1..<3
        #expect(recorder.multiEdits.first?.selectionBefore == firstSelection)
        #expect(
            recorder.multiEdits.first?.replacements == [
                replacement(1..<3, "Z"), replacement(8..<10, "Z"),
            ])
        #expect(storageText == "hZllo wZrld")
    }

    @Test func aPlaceholderInOneOfSeveralSelectionsIsReplacedByExactlyItsBytes() async {
        await load(Data("ab".utf8) + [0xFF] + Data("cd".utf8))
        change([NSRange(location: 2, length: 1), NSRange(location: 4, length: 1)], with: "Z")
        #expect(
            recorder.multiEdits.first?.replacements == [
                replacement(2..<3, "Z"), replacement(4..<5, "Z"),
            ])
    }

    @Test func theIndexesAfterAMultiEditMatchFreshOnes() async throws {
        await load(Data("one\ntwo\r\nthree".utf8))
        change([NSRange(location: 0, length: 3), NSRange(location: 6, length: 3)], with: "x\ny\r")
        guard case .loaded(let loaded) = controller.loadState else {
            Issue.record("not loaded")
            return
        }
        let fresh = TextByteMap(
            TextDecoder.decode(Data(storageText.utf8), as: .utf8), encoding: .utf8)
        let characters = storageText as NSString
        #expect(loaded.lineStarts == LineStarts(storageText))
        for unit in 0...characters.length {
            #expect(
                loaded.byteMap.byteOffset(forUnit: unit, in: characters)
                    == fresh.byteOffset(forUnit: unit, in: characters), "unit \(unit)")
        }
        #expect(controller.lineNumberRuler?.lineStarts == LineStarts(storageText))
    }

    @Test func rangesInAnyOrderAreOfferedSorted() async {
        await load(Data("abcd".utf8))
        let allowed = offer(
            [NSRange(location: 2, length: 1), NSRange(location: 0, length: 1)], ["y", "x"])
        #expect(allowed)
        #expect(
            recorder.multiEdits.first?.replacements == [
                replacement(0..<1, "x"), replacement(2..<3, "y"),
            ])
    }

    @Test func overlappingRangesAreRefused() async {
        await load(Data("abcd".utf8))
        let allowed = offer(
            [NSRange(location: 0, length: 2), NSRange(location: 1, length: 2)], ["x", "y"])
        #expect(!allowed)
        #expect(recorder.multiEdits.isEmpty)
    }

    @Test func rangesAndStringsOfDifferentCountsAreRefused() async {
        await load(Data("abcd".utf8))
        let allowed = offer(
            [NSRange(location: 0, length: 1), NSRange(location: 2, length: 1)], ["x"])
        #expect(!allowed)
        #expect(recorder.multiEdits.isEmpty)
    }

    @Test func anUnencodablePartRefusesTheWholeEdit() async {
        let latin1 = "caf\u{E9} na\u{EF}ve".data(using: .windowsCP1252) ?? Data()
        await load(latin1)
        let allowed = offer(
            [NSRange(location: 0, length: 1), NSRange(location: 2, length: 1)], ["a", "日"])
        #expect(!allowed)
        #expect(recorder.refused.map(\.character) == ["日"])
        #expect(recorder.multiEdits.isEmpty)
    }

    @Test func aMultiEditTheOwnerRefusesLeavesTheStorageAlone() async {
        await load(Data("abcd".utf8))
        recorder.acceptsMultiEdits = false
        change([NSRange(location: 1, length: 0), NSRange(location: 3, length: 0)], with: "x")
        #expect(recorder.multiEdits.count == 1)
        #expect(storageText == "abcd")
    }

    @Test func withoutAnOwnerForMultiEditsTheyAreRefused() async {
        await load(Data("abcd".utf8))
        controller.onMultiEdit = nil
        change([NSRange(location: 1, length: 0), NSRange(location: 3, length: 0)], with: "x")
        #expect(storageText == "abcd")
    }
}
