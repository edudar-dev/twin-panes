import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Replacing a stretch of the shown text for the find bar (docs/spec/editors.md#in-file-find-and-replace).
@MainActor
struct TextModeReplaceTests {
    let controller = TextModeViewController()
    let recorder = Recorder()

    @MainActor final class Recorder {
        var edits: [TextByteEdit] = []
        var acceptsEdits = true
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.edits.append(edit)
            return recorder.acceptsEdits
        }
    }

    private func load(_ text: String) async {
        await controller.load(InMemoryFile(data: Data(text.utf8)))
    }

    private var insertedTexts: [String] {
        recorder.edits.map { String(decoding: $0.bytes, as: UTF8.self) }
    }

    @Test func replacesTheUnitsAsOneEditOfTheirBytes() async {
        await load("one two three")
        #expect(controller.replace(units: 4..<7, with: "2"))
        #expect(controller.shownText == "one 2 three")
        #expect(recorder.edits.map(\.range) == [4..<7])
        #expect(insertedTexts == ["2"])
    }

    @Test func aReplacementAtTheEndAddsNoFinalLineEnding() async {
        await load("one two")
        #expect(controller.replace(units: 4..<7, with: "2"))
        #expect(controller.shownText == "one 2")
        #expect(insertedTexts == ["2"])
    }

    @Test func anEmptyReplacementDeletesTheUnits() async {
        await load("one two")
        #expect(controller.replace(units: 3..<7, with: ""))
        #expect(controller.shownText == "one")
        #expect(recorder.edits.map(\.range) == [3..<7])
    }

    @Test func aRefusedEditLeavesTheTextAndReportsFalse() async {
        await load("one two")
        recorder.acceptsEdits = false
        #expect(!controller.replace(units: 0..<3, with: "1"))
        #expect(controller.shownText == "one two")
    }

    @Test func aCharacterTheEncodingCantHoldIsRefused() async {
        await controller.load(InMemoryFile(data: Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x78])))
        var refused: UnencodableCharacter?
        controller.onRefusedInput = { refused = $0 }
        #expect(!controller.replace(units: 5..<6, with: "\u{1F600}"))
        #expect(refused?.character == "\u{1F600}")
        #expect(controller.shownText == "caf\u{E9} x")
    }

    @Test func aReadOnlyViewRefuses() async {
        await load("one two")
        controller.canEdit = false
        #expect(!controller.replace(units: 0..<3, with: "1"))
        #expect(recorder.edits.isEmpty)
    }

    @Test func unitsPastTheTextAreRefused() async {
        await load("one")
        #expect(!controller.replace(units: 2..<9, with: "x"))
        #expect(recorder.edits.isEmpty)
    }
}
