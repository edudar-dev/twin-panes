import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct StructuredTailTests {
    private let prefixBytes = 64

    private func tail(of data: Data) throws -> StructuredDocument {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StructuredTail-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return try StructuredPreviewLoader.loadTail(url: url, maxPrefixBytes: prefixBytes)
    }

    @Test func aSmallFileIsShownWhole() throws {
        let document = try tail(of: Data("one\ntwo\n".utf8))
        #expect(document == StructuredDocument(text: "one\ntwo\n"))
    }

    @Test func aLargeFileShowsItsLastWholeLines() throws {
        let text = (0..<100).map { "line \($0)\n" }.joined()
        let document = try tail(of: Data(text.utf8))
        #expect(document.isTruncated)
        #expect(document.text.hasSuffix("line 99\n"))
        #expect(document.text.hasPrefix("line "))
        #expect(document.text.utf8.count <= prefixBytes)
        #expect(document.notice?.contains("Following the last") == true)
    }

    @Test func aLongLastLineIsNotCutInsideACharacter() throws {
        let document = try tail(of: Data(String(repeating: "日", count: 100).utf8))
        #expect(!document.text.isEmpty)
        #expect(document.text.allSatisfy { $0 == "日" })
    }

    @Test(arguments: [1, 40])
    func aPartlyWrittenCharacterDoesNotGarbleTheRest(lines: Int) throws {
        let text = String(repeating: "é\n", count: lines)
        let document = try tail(of: Data(text.utf8) + Data("日".utf8).dropLast())
        #expect(document.text.hasSuffix("é\n"))
    }

    @Test(arguments: [String.Encoding.utf8, .utf16LittleEndian])
    func aLastLineLongerThanTheWindowIsShown(encoding: String.Encoding) throws {
        let mark: [UInt8] = encoding == .utf8 ? [] : [0xFF, 0xFE]
        let text = "first\n" + String(repeating: "x", count: 200) + "\n"
        let document = try tail(of: Data(mark) + #require(text.data(using: encoding)))
        #expect(document.text.hasSuffix("x\n"))
    }

    @Test(arguments: [String.Encoding.utf16BigEndian, .utf16LittleEndian])
    func aUTF16TailKeepsItsByteOrder(encoding: String.Encoding) throws {
        let mark: [UInt8] = encoding == .utf16BigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]
        let text = (0..<50).map { "row \($0)\n" }.joined()
        let document = try tail(of: Data(mark) + #require(text.data(using: encoding)))
        #expect(document.text.hasPrefix("row "))
        #expect(document.text.hasSuffix("row 49\n"))
    }
}
