import AppKit
import Foundation
import Testing
import TextEditKit

@testable import EditorKit
@testable import HexViewKit
@testable import TwinPanesCore

@MainActor
@Suite(.serialized) struct EditorModeTests {
    /// "héllo", an invalid byte (a placeholder), "wörld": é is bytes 1-2, the invalid byte
    /// is byte 6, ö is bytes 8-9.
    static let fileBytes = Data("héllo".utf8) + Data([0xFF]) + Data("wörld\n".utf8)
    static let eAcuteBytes: Range<UInt64> = 1..<3
    static let placeholderByte: UInt64 = 6
    static let eAcuteUnits = NSRange(location: 1, length: 1)
    static let placeholderUnits = NSRange(location: 5, length: 1)

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorModeTests-\(UUID().uuidString).txt")

    func makeItem() throws -> EditorItem {
        try Self.fileBytes.write(to: url)
        return try EditorItem(url: url)
    }

    func showText(_ item: EditorItem) async -> TextModeViewController? {
        item.setMode(.text)
        await item.finishTextLoad()
        return item.controller.textController
    }

    @Test func aNewTabShowsHex() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        #expect(item.mode == .hex)
        #expect(item.preferredFirstResponder === item.hexView)
    }

    @Test func hexSelectionInsideAMultiByteCharacterSelectsThatCharacter() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        item.hexView.select(2..<3)
        let text = try #require(await showText(item))
        #expect(text.textView.selectedRange == Self.eAcuteUnits)
    }

    @Test func hexSelectionOfAnInvalidByteSelectsItsPlaceholder() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        item.hexView.select(Self.placeholderByte..<(Self.placeholderByte + 1))
        let text = try #require(await showText(item))
        #expect(text.textView.selectedRange == Self.placeholderUnits)
    }

    @Test func hexCursorBecomesAnEmptyTextSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        item.hexView.go(to: 3)
        let text = try #require(await showText(item))
        #expect(text.textView.selectedRange == NSRange(location: 2, length: 0))
    }

    @Test func textSelectionBecomesTheBytesOfItsCharacters() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(Self.eAcuteUnits)
        item.setMode(.hex)
        #expect(item.hexView.selection.range == Self.eAcuteBytes)
    }

    @Test func textSelectionOfAPlaceholderBecomesItsInvalidByte() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(Self.placeholderUnits)
        item.setMode(.hex)
        #expect(
            item.hexView.selection.range
                == Self.placeholderByte..<(Self.placeholderByte + 1))
    }

    @Test func textAndHexShareSelectionEditsAndSave() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.encodingOverride = .utf8
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.mode == .text)
        let view = try #require(item.textView)
        view.insertText("H", replacementRange: NSRange(location: 0, length: 1))
        view.setSelectedRange(Self.eAcuteUnits)
        item.setMode(.hex)
        #expect(item.hexView.selection.range == Self.eAcuteBytes)
        #expect(item.replace(Self.eAcuteBytes, with: Data("E".utf8), selecting: 1..<2))

        item.setMode(.text)
        await item.finishTextLoad()
        #expect(view.string.hasPrefix("HEllo"))
        item.undoInText()
        await item.finishTextLoad()
        #expect(view.string.hasPrefix("Héllo"))
        item.undoInText()
        await item.finishTextLoad()
        #expect(view.string.hasPrefix("héllo"))
        item.redoInText()
        await item.finishTextLoad()
        item.redoInText()
        await item.finishTextLoad()
        #expect(view.string.hasPrefix("HEllo"))
        try await item.save()
        await item.finishSaving()
        let expected =
            Data("HE".utf8) + Data(Self.fileBytes.dropFirst(Int(Self.eAcuteBytes.upperBound)))
        let onDisk = try Data(contentsOf: url)
        #expect(Array(onDisk) == Array(expected))
    }

    @Test func switchingKeepsDirtyStateAndUndoHistory() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        #expect(item.replace(0..<1, with: Data([0x48]), selecting: 0..<1))
        _ = await showText(item)
        #expect(item.isDirty && item.canUndo)
        item.setMode(.hex)
        #expect(item.isDirty && item.canUndo)
        #expect(item.undo() != nil)
        #expect(!item.isDirty)
    }

    @Test func aHexEditShowsInTextAfterSwitching() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        let text = try #require(await showText(item))
        item.setMode(.hex)
        #expect(item.replace(0..<1, with: Data([0x48]), selecting: 0..<1))
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(text.textView.string.hasPrefix("Héllo"))
    }

    @Test func switchingEndsTheTypingBurst() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        _ = item.controller.view
        item.isInsertMode = false
        item.hexView.go(to: 0)
        item.hexView.insertText("41")
        #expect(item.lastTyping != nil)
        item.setMode(.text)
        #expect(item.lastTyping == nil)
    }

    @Test func hexOnlyCommandsAreDisabledInTextMode() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        let hexOnly: [Selector] = [
            #selector(HexEditorViewController.copyAsHex(_:)),
            #selector(HexEditorViewController.copyAsText(_:)),
            #selector(HexEditorViewController.saveSelection(_:)),
            #selector(HexEditorViewController.toggleInspector(_:)),
            #selector(HexEditorViewController.toggleInsertMode(_:)),
            #selector(HexEditorViewController.setBytesPerRow(_:)),
            #selector(HexEditorViewController.setGrouping(_:)),
            #selector(HexEditorViewController.setOffsetBase(_:)),
            #selector(HexEditorViewController.setTextEncoding(_:)),
            #selector(HexEditorViewController.setByteOrder(_:)),
        ]
        // Byte order is offered only for groups.
        item.hexView.options.grouping = 2
        func enabled(_ action: Selector) -> Bool {
            controller.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: ""))
        }
        #expect(hexOnly.allSatisfy(enabled))
        _ = await showText(item)
        #expect(hexOnly.allSatisfy { !enabled($0) })
        item.setMode(.hex)
        #expect(hexOnly.allSatisfy(enabled))
    }

    @Test func modeItemsShowACheckmarkOnTheCurrentMode() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let controller = item.controller
        let text = NSMenuItem(
            title: "Text", action: #selector(HexEditorViewController.showTextMode(_:)),
            keyEquivalent: "")
        let hex = NSMenuItem(
            title: "Hex", action: #selector(HexEditorViewController.showHexMode(_:)),
            keyEquivalent: "")
        #expect(controller.validateMenuItem(text) && controller.validateMenuItem(hex))
        #expect(text.state == .off && hex.state == .on)
        controller.showTextMode(nil)
        #expect(controller.validateMenuItem(text) && controller.validateMenuItem(hex))
        #expect(text.state == .on && hex.state == .off)
        #expect(item.mode == .text)
    }

    @Test func theFirstResponderFollowsTheMode() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try #require(await showText(item))
        #expect(item.preferredFirstResponder === text.textView)
        item.setMode(.hex)
        #expect(item.preferredFirstResponder === item.hexView)
    }

    @Test func standardCopyCopiesTheReadOnlyTextSelection() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let text = try #require(await showText(item))
        text.textView.setSelectedRange(NSRange(location: 0, length: 3))
        let copyItem = NSMenuItem(
            title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        #expect(text.textView.validateUserInterfaceItem(copyItem))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(
            text.textView.writeSelection(
                to: pasteboard, types: text.textView.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "hél")
    }
}
