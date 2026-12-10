import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// A line with a two-byte character, then a CR LF one.
private let text = Data("aé b\r\ncd".utf8)

private func indexed(
    _ data: Data, as encoding: TextEncoding = .utf8, scanning: Bool = true
) throws -> IndexedText {
    var scanner = SparseLineScanner(
        EncodingDetection(encoding: encoding, byteOrderMarkLength: 0))
    let source = InMemoryFile(data: data)
    while scanning, !scanner.index.isComplete { try scanner.scanChunk(of: source) }
    return IndexedText(source: source, index: scanner.index)
}

@Suite struct LargeTextCaretReportTests {
    @Test func theColumnCountsCharactersNotBytes() throws {
        let report = try indexed(text).caretReport(selecting: 4..<4)
        #expect(report.position == .known(line: 1, column: 4, isColumnTruncated: false))
        #expect(report.selection == nil)
    }

    @Test func aSelectionIsReportedWhereItBegins() throws {
        let report = try indexed(text).caretReport(selecting: 1..<8)
        #expect(report.position == .known(line: 1, column: 2, isColumnTruncated: false))
        // é, space, b, the CR LF as one, c.
        #expect(
            report.selection == LargeTextStatus.Selection(byteCount: 7, characterCount: 5))
    }

    @Test func aLaterLineCountsFromItsOwnStart() throws {
        let report = try indexed(text).caretReport(selecting: 8..<8)
        #expect(report.position == .known(line: 2, column: 2, isColumnTruncated: false))
    }

    @Test func aCaretPastTheIndexHasNoPositionButItsSelectionIsCounted() throws {
        let report = try indexed(text, scanning: false).caretReport(selecting: 7..<9)
        #expect(report.position == .pending)
        #expect(report.selection?.characterCount == 2)
    }

    @Test func countingStopsAtTheLimitInCodeUnits() throws {
        let limit = LineColumn.scanLimit
        let overLimit = String(repeating: "a", count: limit + 2)
        let data = try #require(overLimit.data(using: .utf16LittleEndian))
        let end = UInt64(data.count)
        let report = try indexed(data, as: .utf16LittleEndian)
            .caretReport(selecting: 0..<end)
        #expect(
            report.selection
                == LargeTextStatus.Selection(
                    byteCount: end, characterCount: limit, isCharacterCountTruncated: true))
        let caret = try indexed(data, as: .utf16LittleEndian).caretReport(selecting: end..<end)
        #expect(
            caret.position == .known(line: 1, column: limit + 1, isColumnTruncated: true))
    }
}
