import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// The text reads each version of the file in the encoding its bytes have, through undo
/// and redo of a conversion (D70, docs/spec/editors.md#editable-text-mode). A conversion is stood in for by a
/// session edit that replaces the whole file, noted like the real one will be.
@MainActor
@Suite(.serialized) struct EditorTextEncodingFollowsBytesTests {
    static let text = "caf\u{E9} au lait \u{2019}\nsecond line\n"
    static let insertAtSelection = NSRange(location: NSNotFound, length: 0)
    static let utf8 = EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
    static let windows1252 = EncodingDetection(encoding: .windowsLatin1, byteOrderMarkLength: 0)
    static let utf16 = EncodingDetection(encoding: .utf16LittleEndian, byteOrderMarkLength: 2)
    static let utf16Mark = Data([0xFF, 0xFE])
    static let accentByte = UInt8(0xE9)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextEncodingFollowsBytesTests-\(UUID().uuidString).txt")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)

    func makeItem(_ bytes: Data) async throws -> EditorItem {
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.setMode(.text)
        await item.finishTextLoad()
        return item
    }

    func windows1252Item() async throws -> EditorItem {
        try await makeItem(try #require(Self.text.data(using: .windowsCP1252)))
    }

    func utf16Item() async throws -> EditorItem {
        try await makeItem(
            Self.utf16Mark + (try #require(Self.text.data(using: .utf16LittleEndian))))
    }

    func shownEncoding(_ item: EditorItem) throws -> EncodingDetection {
        let text = try #require(item.controller.textController)
        guard case .loaded(let loaded) = text.loadState else {
            Issue.record("the text is loaded")
            return Self.utf8
        }
        return loaded.detection
    }

    /// Stands in for the conversion: every byte replaced by the text's UTF-8, then noted.
    func convertToUTF8(_ item: EditorItem) throws {
        let before = item.snapshot
        let fromEncoding = try shownEncoding(item)
        try item.session.replace(
            0..<item.length, with: Data(Self.text.utf8), selectionBefore: 0..<0,
            selectionAfter: 0..<0)
        item.noteConversion(
            from: before, fromEncoding: fromEncoding, to: item.snapshot, toEncoding: Self.utf8)
    }

    func undo(_ item: EditorItem) async {
        item.undoInText()
        await item.finishTextLoad()
    }

    func redo(_ item: EditorItem) async {
        item.redoInText()
        await item.finishTextLoad()
    }

    func type(_ text: String, atUnit unit: Int, in item: EditorItem) throws {
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: unit, length: 0))
        textView.insertText(text, replacementRange: Self.insertAtSelection)
    }

    /// The view shows `text` in `encoding`, which is also what the status line names, and
    /// the storage and the indexes are what a fresh load in that encoding gives.
    func expectShows(
        _ text: String, as encoding: EncodingDetection, in item: EditorItem
    ) async throws {
        #expect(item.textView?.string == text)
        #expect(try shownEncoding(item) == encoding)
        #expect(item.statusText.contains(TextStatus.name(of: encoding.encoding)))
        let fresh = TextModeViewController()
        await fresh.load(item.snapshot, as: encoding)
        guard case .loaded(let shown) = try #require(item.controller.textController).loadState,
            case .loaded(let reloaded) = fresh.loadState
        else {
            Issue.record("both texts load")
            return
        }
        #expect(item.textView?.string == fresh.textView.string)
        #expect(shown.lineStarts == reloaded.lineStarts)
        #expect(shown.byteMap.byteCount == reloaded.byteMap.byteCount)
    }

    @Test func aConversionShowsTheSameCharactersInUTF8() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try await expectShows(Self.text, as: Self.windows1252, in: item)
        try convertToUTF8(item)
        await item.finishTextLoad()
        try await expectShows(Self.text, as: Self.utf8, in: item)
    }

    @Test func undoOfAConversionReadsTheOldEncodingAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        try await expectShows(Self.text, as: Self.windows1252, in: item)
        #expect(try item.read(3..<4) == Data([Self.accentByte]))
    }

    @Test func redoOfAConversionReadsUTF8Again() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        await redo(item)
        try await expectShows(Self.text, as: Self.utf8, in: item)
    }

    @Test func undoAndRedoOverAndOverKeepFollowingTheBytes() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        for _ in 0..<3 {
            await undo(item)
            try await expectShows(Self.text, as: Self.windows1252, in: item)
            await redo(item)
            try await expectShows(Self.text, as: Self.utf8, in: item)
        }
    }

    @Test func typingAfterUndoOfAConversionEncodesInTheOldEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        try type("\u{E9}", atUnit: 4, in: item)
        #expect(try item.read(4..<5) == Data([Self.accentByte]))
        #expect(item.length == UInt64(Self.text.unicodeScalars.count + 1))
    }

    @Test func typingAfterAConversionEncodesInUTF8() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        try type("\u{E9}", atUnit: 4, in: item)
        #expect(try item.read(5..<7) == Data("\u{E9}".utf8))
    }

    @Test func undoOfAConversionBringsTheByteOrderMarkBack() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await utf16Item()
        try await expectShows(Self.text, as: Self.utf16, in: item)
        try convertToUTF8(item)
        await item.finishTextLoad()
        try await expectShows(Self.text, as: Self.utf8, in: item)
        await undo(item)
        try await expectShows(Self.text, as: Self.utf16, in: item)
        #expect(try item.read(0..<2) == Self.utf16Mark)
    }

    @Test func twoUndosAfterTypingPastAConversionLandOnTheOldEncoding() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        try type("x", atUnit: 0, in: item)
        await item.finishTextLoad()
        await undo(item)
        try await expectShows(Self.text, as: Self.utf8, in: item)
        await undo(item)
        try await expectShows(Self.text, as: Self.windows1252, in: item)
    }

    @Test func aTreeNobodyRecordedKeepsTheShownEncodingInAWindow() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        let loads = try #require(item.controller.textController).latestLoad
        try item.session.replace(
            0..<1, with: Data("C".utf8), selectionBefore: 0..<0, selectionAfter: 0..<0)
        await item.finishTextLoad()
        #expect(try #require(item.controller.textController).latestLoad == loads)
        try await expectShows("C" + Self.text.dropFirst(), as: Self.windows1252, in: item)
    }

    @Test func aReloadFromDiskForgetsWhatWasRecorded() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()
        try await expectShows(Self.text, as: Self.windows1252, in: item)
        #expect(item.recordedEncodings.count == 0)
    }

    @Test func aRevertForgetsVersionsNoHistoryReaches() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        item.session.revert()
        await item.finishTextLoad()
        try await expectShows(Self.text, as: Self.windows1252, in: item)
        #expect(item.recordedEncodings.count == 1)
    }

    @Test func aNewEditAfterUndoForgetsTheVersionItCutOff() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        try type("x", atUnit: 0, in: item)
        await item.finishTextLoad()
        #expect(item.recordedEncodings.count == 1)
    }

    @Test func redoOfAConversionLoadsTheWholeFileOnceAsUTF8() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await windows1252Item()
        try convertToUTF8(item)
        await item.finishTextLoad()
        await undo(item)
        let loads = try #require(item.controller.textController).latestLoad
        await redo(item)
        #expect(try #require(item.controller.textController).latestLoad == loads + 1)
        try await expectShows(Self.text, as: Self.utf8, in: item)
    }
}
