import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Return inserts the file's line ending and Tab a tab, as ordinary edits (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeReturnTabTests {
    let controller = TextModeViewController()
    let recorder = Recorder()

    @MainActor final class Recorder {
        var singleEdits: [TextByteEdit] = []
    }

    init() {
        controller.canEdit = true
        controller.onEdit = { [recorder] edit in
            recorder.singleEdits.append(edit)
            return true
        }
    }

    private var textView: NSTextView { controller.textView }
    private var storageText: String { textView.textStorage?.string ?? "" }

    private func load(_ text: String, as encoding: String.Encoding = .utf8) async {
        let data = text.data(using: encoding) ?? Data()
        await controller.load(InMemoryFile(data: data))
    }

    private func pressReturn(at location: Int) {
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    private func expectReturnInserts(_ ending: String, in text: String) async {
        await load(text)
        let caret = min(1, text.utf16.count)
        pressReturn(at: caret)
        let expected = (text as NSString).replacingCharacters(
            in: NSRange(location: caret, length: 0), with: ending)
        #expect(recorder.singleEdits.map { String(decoding: $0.bytes, as: UTF8.self) } == [ending])
        #expect(storageText == expected)
        #expect(
            textView.selectedRange() == NSRange(location: caret + ending.utf16.count, length: 0))
    }

    @Test func returnInALFFileInsertsLF() async { await expectReturnInserts("\n", in: "ab\ncd\n") }
    @Test func returnInACRLFFileInsertsCRLF() async {
        await expectReturnInserts("\r\n", in: "ab\r\ncd\r\n")
    }
    @Test func returnInACRFileInsertsCR() async { await expectReturnInserts("\r", in: "ab\rcd\r") }
    @Test func returnInAMixedFileInsertsTheMostCommonEnding() async {
        await expectReturnInserts("\r\n", in: "a\r\nb\r\nc\n")
    }
    @Test func returnInAnEmptyFileInsertsLF() async { await expectReturnInserts("\n", in: "") }
    @Test func returnInAFileWithoutLineEndingsInsertsLF() async {
        await expectReturnInserts("\n", in: "abc")
    }

    @Test func returnInAUTF16CRLFFileInsertsFourBytes() async {
        await load("\u{FEFF}a\r\nb\r\n", as: .utf16LittleEndian)
        pressReturn(at: 1)
        let cursor: UInt64 = 4
        #expect(
            recorder.singleEdits == [
                TextByteEdit(
                    range: cursor..<cursor, bytes: Data([0x0D, 0, 0x0A, 0]),
                    selectionBefore: cursor..<cursor, selectionAfter: cursor + 4..<cursor + 4)
            ])
    }

    @Test func returnUpdatesTheLineIndex() async {
        await load("ab\r\ncd")
        pressReturn(at: 1)
        guard case .loaded(let loaded) = controller.loadState else {
            Issue.record("not loaded")
            return
        }
        #expect(loaded.lineStarts == LineStarts(storageText))
        #expect(loaded.lineStarts.lineCount == 3)
    }

    @Test func theOtherLineBreakCommandsInsertTheFilesEndingToo() async {
        for command in [
            #selector(NSResponder.insertLineBreak(_:)),
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
        ] {
            await load("ab\r\n")
            textView.setSelectedRange(NSRange(location: 1, length: 0))
            textView.doCommand(by: command)
            #expect(storageText == "a\r\nb\r\n", "\(command)")
        }
    }

    @Test func returnInAReadOnlyViewChangesNothing() async {
        await load("ab\n")
        controller.canEdit = false
        pressReturn(at: 1)
        #expect(storageText == "ab\n")
        #expect(recorder.singleEdits.isEmpty)
    }

    @Test func tabInsertsATabAsAnEdit() async {
        await load("ab")
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(recorder.singleEdits.map(\.bytes) == [Data("\t".utf8)])
        #expect(storageText == "a\tb")
    }

    @Test func aTabKeyPressInTheWindowInsertsATab() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        await load("ab")
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
            keyCode: 48)
        textView.keyDown(with: try #require(event))
        #expect(storageText == "a\tb")
    }
}
