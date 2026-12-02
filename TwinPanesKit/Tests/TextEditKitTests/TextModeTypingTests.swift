import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private struct MemoryBytes: ByteReading {
    let data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

/// Typing in the text view reaches the owner as byte edits (`docs/plans/M9a.md`, D-e).
@MainActor
struct TextModeTypingTests {
    private static let windowSize = NSSize(width: 400, height: 300)
    private static let longLineLength = 5_000
    private static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    private static let utf16LittleEndianMark = Data([0xFF, 0xFE])

    let controller = TextModeViewController()
    let recorder = EditRecorder()

    @MainActor final class EditRecorder {
        var edits: [TextByteEdit] = []
        var refused: [UnencodableCharacter] = []
        var selectionChanges = 0
        var acceptsEdits = true
        var lineCountSeenOnSelectionChange: Int?
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.edits.append(edit)
            return recorder.acceptsEdits
        }
        controller.onRefusedInput = { [recorder] in recorder.refused.append($0) }
    }

    private var textView: NSTextView { controller.textView }
    private var storageText: String { textView.textStorage?.string ?? "" }

    private func load(_ data: Data) async {
        await controller.load(MemoryBytes(data: data))
    }

    private func type(_ text: String, at selection: NSRange) {
        textView.setSelectedRange(selection)
        textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    private static let windowsLatin1Bytes = Data(
        "He said \u{201C}caf\u{E9}\u{201D} \u{2014} na\u{EF}ve.\n".data(using: .windowsCP1252)!)

    private var loaded: LoadedText? {
        if case .loaded(let loaded) = controller.loadState { return loaded }
        return nil
    }

    @Test func typingACharacterIsOneUTF8ByteEditAtTheCursor() async {
        await load(Data("héllo".utf8))
        type("x", at: NSRange(location: 2, length: 0))
        let cursor: UInt64 = 3
        #expect(
            recorder.edits == [
                TextByteEdit(
                    range: cursor..<cursor, bytes: Data("x".utf8), selectionBefore: cursor..<cursor,
                    selectionAfter: cursor + 1..<cursor + 1)
            ])
        #expect(storageText == "héxllo")
    }

    @Test func typingOverASelectionReplacesItsBytes() async {
        await load(Data("héllo".utf8))
        type("ü", at: NSRange(location: 1, length: 2))
        let selected: Range<UInt64> = 1..<4
        #expect(
            recorder.edits == [
                TextByteEdit(
                    range: selected, bytes: Data("ü".utf8), selectionBefore: selected,
                    selectionAfter: 3..<3)
            ])
    }

    @Test func typingInAUTF16FileCountsTheByteOrderMarkAndEncodesTwoBytes() async {
        await load(Self.utf16LittleEndianMark + Data("ab".utf16.flatMap { [UInt8($0), 0] }))
        type("c", at: NSRange(location: 1, length: 0))
        let cursor: UInt64 = 4
        #expect(
            recorder.edits == [
                TextByteEdit(
                    range: cursor..<cursor, bytes: Data([0x63, 0]),
                    selectionBefore: cursor..<cursor,
                    selectionAfter: cursor + 2..<cursor + 2)
            ])
    }

    @Test func typingInAWindowsLatin1FileEncodesOneByte() async throws {
        await load(Self.windowsLatin1Bytes)
        #expect(loaded?.detection.encoding == .windowsLatin1)
        type("€", at: NSRange(location: 0, length: 0))
        let euroInWindowsLatin1 = Data([0x80])
        #expect(recorder.edits.first?.bytes == euroInWindowsLatin1)
        #expect(recorder.edits.first?.range == 0..<0)
    }

    @Test func aCharacterTheEncodingCantHoldIsRefusedAndReported() async {
        await load(Self.windowsLatin1Bytes)
        let before = storageText
        type("日", at: NSRange(location: 1, length: 0))
        #expect(recorder.refused.map(\.character) == ["日"])
        #expect(recorder.edits.isEmpty)
        #expect(storageText == before)
    }

    @Test func aSessionThatRefusesTheEditLeavesTheStorageAlone() async {
        await load(Data("abc".utf8))
        recorder.acceptsEdits = false
        type("x", at: NSRange(location: 1, length: 0))
        #expect(recorder.edits.count == 1)
        #expect(storageText == "abc")
    }

    @Test func aMultiRangeEditIsRefusedUntilMultiSelectionIsSupported() async {
        await load(Data("abcd".utf8))
        let ranges = [NSRange(location: 0, length: 1), NSRange(location: 2, length: 1)]
        let allowed =
            textView.delegate?.textView?(
                textView, shouldChangeTextInRanges: ranges.map(NSValue.init(range:)),
                replacementStrings: ["x", "y"]) ?? true
        #expect(!allowed)
        #expect(recorder.edits.isEmpty)
    }

    @Test func theViewIsEditableOnlyOnceLoadedAndWhenTheOwnerAllowsIt() async {
        #expect(!textView.isEditable)
        await load(Data("abc".utf8))
        #expect(textView.isEditable)
        #expect(!textView.allowsUndo)
        controller.canEdit = false
        #expect(!textView.isEditable)
    }

    @Test func aFailedLoadLeavesTheViewReadOnly() async {
        await controller.load(MemoryBytes(data: Data("abc".utf8)))
        struct Unreadable: ByteReading {
            let length: UInt64 = 4
            func read(_ range: Range<UInt64>) throws -> Data {
                throw ByteSourceError.readFailed(offset: 0, errno: EIO)
            }
        }
        await controller.load(Unreadable())
        #expect(!textView.isEditable)
    }

    @Test func theIndexesAfterTypingMatchFreshOnes() async throws {
        await load(Data("one\ntwo\r\nthree".utf8))
        type("x\ny\r", at: NSRange(location: 6, length: 3))
        let loaded = try #require(loaded)
        let decoded = TextDecoder.decode(Data(storageText.utf8), as: .utf8)
        let fresh = TextByteMap(decoded, encoding: .utf8)
        let characters = storageText as NSString
        #expect(loaded.lineStarts == LineStarts(storageText))
        for unit in 0...characters.length {
            #expect(
                loaded.byteMap.byteOffset(forUnit: unit, in: characters)
                    == fresh.byteOffset(forUnit: unit, in: characters), "unit \(unit)")
        }
    }

    @Test func theRulerFollowsTheLinesAfterTyping() async {
        await load(Data("one\ntwo".utf8))
        type("\n\n", at: NSRange(location: 3, length: 0))
        #expect(controller.lineNumberRuler?.lineStarts == LineStarts(storageText))
    }

    @Test func theOwnerHearsOfTheEditOnlyOnceTheIndexesAreCurrent() async {
        await load(Data("one\ntwo".utf8))
        controller.onSelectionChange = { [recorder, controller] in
            if case .loaded(let loaded) = controller.loadState {
                recorder.lineCountSeenOnSelectionChange = loaded.lineStarts.lineCount
            }
        }
        type("\n", at: NSRange(location: 3, length: 0))
        #expect(recorder.lineCountSeenOnSelectionChange == 3)
    }

    @Test func typedTextAfterAPlaceholderHasNoTint() async throws {
        await load(Data("éé".utf8) + [0xFF] + Data("b".utf8))
        let afterPlaceholder = 3
        type("z", at: NSRange(location: afterPlaceholder, length: 0))
        let storage = try #require(textView.textStorage)
        let tint = storage.attribute(.backgroundColor, at: afterPlaceholder, effectiveRange: nil)
        #expect(tint == nil)
        let placeholderTint = storage.attribute(.backgroundColor, at: 2, effectiveRange: nil)
        #expect(placeholderTint as? NSColor == TextModeViewController.placeholderBackground)
    }

    @Test func theUnwrappedViewWidensWhenTypingLengthensTheLongestLine() async {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(Self.windowSize)
        await load(Data("short\nline\n".utf8))
        controller.setWrapsLines(false)
        window.layoutIfNeeded()
        let widthBefore = textView.frame.width
        type(
            String(repeating: "w", count: Self.longLineLength), at: NSRange(location: 5, length: 0))
        window.layoutIfNeeded()
        #expect(textView.frame.width > widthBefore)
    }

    @Test func typingKeepsTextKit2() async {
        await load(Data("abc".utf8))
        type("d", at: NSRange(location: 3, length: 0))
        #expect(textView.textLayoutManager != nil)
    }
}
