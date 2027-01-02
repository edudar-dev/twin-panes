import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Text › Encoding on an item (D70, docs/spec/editors.md#editable-text-mode): the bytes are read again, the file
/// and the undo history stay as they are.
@MainActor
@Suite(.serialized) struct EditorReadAsEncodingTests {
    /// 0x92 is a curly apostrophe in Windows-1252 and an i with an acute accent in Mac Roman.
    static let apostropheByte = UInt8(0x92)
    static let windows1252Text = "it\u{2019}s\n"
    static let macRomanText = "it\u{ED}s\n"
    static let apostropheBytes = Data([0x69, 0x74, apostropheByte, 0x73, 0x0A])

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorReadAsEncodingTests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    func makeItem(_ bytes: Data = apostropheBytes) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    func read(_ item: EditorItem, as encoding: TextEncoding?) async {
        item.readText(as: encoding)
        await item.finishTextLoad()
    }

    func savedState(of item: EditorItem) throws -> EditorState {
        let saved = try #require(item.restorableState)
        return try #require(EditorItem.editorState(from: saved))
    }

    func shownText(_ item: EditorItem) -> String? { item.textView?.string }

    @Test func aPickedEncodingDecodesTheBytesAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        #expect(item.textEncoding == .windowsLatin1)
        await read(item, as: .macRoman)
        #expect(item.textEncoding == .macRoman)
        #expect(shownText(item) == Self.macRomanText)
    }

    @Test func aPickChangesNeitherTheFileNorTheUndoHistory() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .macRoman)
        #expect(try item.read(0..<item.length) == Self.apostropheBytes)
        #expect(!item.isDirty)
        #expect(!item.canUndo)
    }

    @Test func automaticGoesBackToDetection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .macRoman)
        await read(item, as: nil)
        #expect(item.textEncoding == .windowsLatin1)
        #expect(shownText(item) == Self.windows1252Text)
    }

    @Test func theSelectionStaysOnTheSameBytes() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.textView?.setSelectedRange(NSRange(location: 3, length: 1))
        await read(item, as: .macRoman)
        #expect(item.textView?.selectedRange == NSRange(location: 3, length: 1))
    }

    @Test func typingAfterAPickKeepsTheEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .macRoman)
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.insertText("\u{ED}", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(try item.read(0..<1) == Data([Self.apostropheByte]))
        #expect(item.textEncoding == .macRoman)
    }

    @Test func aPickIsNotAvailableInHex() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.setMode(.hex)
        #expect(!item.canReadTextAsAnotherEncoding)
        item.readText(as: .macRoman)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textEncoding == .windowsLatin1)
    }

    @Test func aPickSurvivesAReloadOfTheText() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .macRoman)
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()
        #expect(item.textEncoding == .macRoman)
    }

    @Test func conversionEndsThePick() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .windowsLatin1)
        item.convertToUTF8()
        await item.finishTextLoad()
        #expect(item.textEncoding == .utf8)
        #expect(item.encodingOverride == nil)
    }

    @Test func undoAndRedoOfAConversionShowEachVersionAsLastChosenForIt() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        item.convertToUTF8()
        await item.finishTextLoad()
        await read(item, as: .macRoman)
        let utf8Bytes = Data(Self.windows1252Text.utf8)
        #expect(try item.read(0..<item.length) == utf8Bytes)

        item.undoInText()
        await item.finishTextLoad()
        #expect(item.textEncoding == .windowsLatin1)
        #expect(shownText(item) == Self.windows1252Text)
        await read(item, as: .macRoman)
        #expect(shownText(item) == Self.macRomanText)

        item.redoInText()
        await item.finishTextLoad()
        #expect(item.textEncoding == .macRoman)
        item.undoInText()
        await item.finishTextLoad()
        #expect(item.textEncoding == .macRoman)
    }

    @Test func queuedEncodingChangeSurvivesTextHandoff() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let peer = EditorItem(session: item.session)
        defer {
            peer.willClose()
            item.willClose()
        }
        await read(item, as: .windowsLatin1)
        item.readText(as: .macRoman)
        item.setMode(.hex)
        peer.setMode(.text)
        peer.setMode(.hex)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textEncoding == .macRoman)
        #expect(item.textView?.string == Self.macRomanText)
        #expect(item.textView?.isEditable == true)
    }

    @Test func theChoiceIsSavedWithTheTab() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        await read(item, as: .macRoman)
        let saved = try #require(item.restorableState)
        let state = try #require(EditorItem.editorState(from: saved))
        #expect(state.encodingOverride == TextEncoding.macRoman.rawValue)

        let tab = try EditorItem(url: url)
        tab.restoreView(state)
        await tab.finishTextLoad()
        #expect(tab.textEncoding == .macRoman)
        #expect(tab.textView?.string == Self.macRomanText)
    }

    @Test func aStateWithoutAChoiceReadsByDetection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        let state = try savedState(of: item)
        #expect(state.encodingOverride == nil)
        let tab = try EditorItem(url: url)
        tab.restoreView(state)
        await tab.finishTextLoad()
        #expect(tab.textEncoding == .windowsLatin1)
    }

    @Test func anUnknownSavedEncodingReadsByDetection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem()
        var state = try savedState(of: item)
        state.encodingOverride = "shift-jis"
        let tab = try EditorItem(url: url)
        tab.restoreView(state)
        await tab.finishTextLoad()
        #expect(tab.textEncoding == .windowsLatin1)
    }
}
