import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Text › Line Endings on an item (D72, D73, docs/spec/editors.md#editable-text-mode).
@MainActor
@Suite(.serialized) struct EditorLineEndingsTests {
    /// Not text in UTF-8; the file is mostly valid UTF-8 with it, so it reads as UTF-8.
    static let strayByte = Data([0xFF])

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorLineEndingsTests-\(UUID().uuidString).txt")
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

    func convert(_ item: EditorItem, to target: LineEnding) async {
        item.convertLineEndings(to: target)
        await item.finishTextLoad()
    }

    func bytes(_ item: EditorItem) throws -> Data { try item.read(0..<item.length) }

    @Test func convertsCRLFToLFAsOneUndoStepAndTheTextKeepsItsLines() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("one\r\ntwo\r\n".utf8))
        await convert(item, to: .lf)
        #expect(try bytes(item) == Data("one\ntwo\n".utf8))
        #expect(item.textView?.string == "one\ntwo\n")
        #expect(item.textLineEndings == LineEndingCounts(lf: 2))
        #expect(item.statusText.contains("LF") && !item.statusText.contains("CRLF"))
        item.undoInText()
        await item.finishTextLoad()
        #expect(try bytes(item) == Data("one\r\ntwo\r\n".utf8) && !item.isDirty)
        #expect(item.textLineEndings == LineEndingCounts(crlf: 2))
        #expect(item.statusText.contains("CRLF"))
        #expect(!item.canUndo)
    }

    @Test func redoConvertsAgain() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("one\r\ntwo\r\n".utf8))
        await convert(item, to: .cr)
        item.undoInText()
        await item.finishTextLoad()
        item.redoInText()
        await item.finishTextLoad()
        #expect(try bytes(item) == Data("one\rtwo\r".utf8))
        #expect(item.textLineEndings == LineEndingCounts(cr: 2))
    }

    @Test func aMixedFileBecomesOneKindAndIsNoLongerMixed() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("a\r\nb\nc\rd".utf8))
        #expect(item.statusText.contains("Mixed"))
        await convert(item, to: .crlf)
        #expect(try bytes(item) == Data("a\r\nb\r\nc\r\nd".utf8))
        #expect(!item.statusText.contains("Mixed") && item.statusText.contains("CRLF"))
    }

    @Test func bytesThatAreNotTextStayAsTheyWere() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let original =
            Data("caf\u{E9}\r\nna\u{EF}ve\r\n".utf8) + Self.strayByte + Data("x\r\n".utf8)
        let item = try await makeItem(original)
        await convert(item, to: .lf)
        let expected = Data("caf\u{E9}\nna\u{EF}ve\n".utf8) + Self.strayByte + Data("x\n".utf8)
        #expect(try bytes(item) == expected)
    }

    @Test(arguments: [String.Encoding.utf16LittleEndian, .utf16BigEndian])
    func utf16KeepsItsByteOrderMarkAndTwoByteUnits(encoding: String.Encoding) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        // Without a byte order mark, ASCII in UTF-16 would be read as UTF-8 (D-b).
        let mark = "\u{FEFF}"
        let source = try #require((mark + "a\r\nb\r\n").data(using: encoding))
        let item = try await makeItem(source)
        await convert(item, to: .lf)
        let expected = try #require((mark + "a\nb\n").data(using: encoding))
        #expect(try bytes(item) == expected)
    }

    @Test func returnTypesTheNewEndingAfterAConversion() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("a\r\nb\r\n".utf8))
        await convert(item, to: .lf)
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(textView.string == "\na\nb\n")
    }

    @Test func offersOnlyWhatChangesTheFile() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("a\r\nb\r\n".utf8))
        #expect(item.canConvertLineEndings(to: .lf) && item.canConvertLineEndings(to: .cr))
        #expect(!item.canConvertLineEndings(to: .crlf))
    }

    @Test func offersNothingForAFileWithoutLineEndings() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("no endings".utf8))
        #expect(LineEnding.allCases.allSatisfy { !item.canConvertLineEndings(to: $0) })
    }

    @Test func offersNothingInHex() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("a\r\nb\r\n".utf8))
        item.setMode(.hex)
        #expect(LineEnding.allCases.allSatisfy { !item.canConvertLineEndings(to: $0) })
    }

    @Test func offersNothingForAnEmptyFile() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data())
        #expect(LineEnding.allCases.allSatisfy { !item.canConvertLineEndings(to: $0) })
    }

    @Test func typedReturnsKeepTheCountsSoALaterConversionIsOffered() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await makeItem(Data("ab".utf8))
        let textView = try #require(item.textView)
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(item.canConvertLineEndings(to: .crlf))
    }
}
