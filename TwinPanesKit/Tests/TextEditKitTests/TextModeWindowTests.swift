import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

struct WindowScenario: CustomTestStringConvertible, Sendable {
    let name: String
    let file: [UInt8]
    let encoding: TextEncoding
    let range: Range<UInt64>
    let replacement: [UInt8]
    var testDescription: String { name }
}

/// Applying a changed window of the file to the text view (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeWindowTests {
    nonisolated static let scenarios: [WindowScenario] = [
        WindowScenario(
            name: "replace in the middle", file: utf8(windowLines), encoding: .utf8, range: 8..<10,
            replacement: utf8("OVO!")),
        WindowScenario(
            name: "replace at the start", file: utf8(windowLines), encoding: .utf8, range: 0..<2,
            replacement: utf8("AL\nPH")),
        WindowScenario(
            name: "append at the end", file: utf8(windowLines), encoding: .utf8, range: 26..<26,
            replacement: utf8("echo\n")),
        WindowScenario(
            name: "delete a line", file: utf8(windowLines), encoding: .utf8, range: 6..<12,
            replacement: []),
        WindowScenario(
            name: "insert between a CR and an LF", file: utf8("one\r\ntwo\r\nthree\r\n"),
            encoding: .utf8, range: 4..<4, replacement: utf8("x")),
        WindowScenario(
            name: "join a CR and an LF", file: utf8("one\rx\ntwo\n"), encoding: .utf8,
            range: 4..<5, replacement: []),
        WindowScenario(
            name: "multi-byte characters", file: utf8(windowAccented), encoding: .utf8,
            range: 8..<10,
            replacement: utf8("\u{1F600}x")),
        WindowScenario(
            name: "create a placeholder", file: utf8(windowAccented), encoding: .utf8, range: 2..<2,
            replacement: [0xFF]),
        WindowScenario(
            name: "destroy a placeholder", file: utf8(windowAccented) + [0xFF] + utf8("tail\n"),
            encoding: .utf8, range: 19..<20, replacement: utf8("z")),
        WindowScenario(
            name: "UTF-16 little endian", file: utf16(windowLines, bigEndian: false),
            encoding: .utf16LittleEndian, range: 14..<18, replacement: [0x5A, 0, 0x0A, 0]),
        WindowScenario(
            name: "UTF-16 big endian", file: utf16(windowLines, bigEndian: true),
            encoding: .utf16BigEndian, range: 14..<18, replacement: [0, 0x5A, 0, 0x0A]),
        WindowScenario(
            name: "UTF-16 with a lone surrogate placeholder",
            file: utf16(windowLines, bigEndian: false), encoding: .utf16LittleEndian,
            range: 14..<14,
            replacement: [0x00, 0xD8]),
        WindowScenario(
            name: "single-byte encoding",
            file: [0x93, 0x68, 0x69, 0x94, 0x0A, 0x6E, 0x80, 0x0A],
            encoding: .windowsLatin1, range: 5..<6, replacement: [0x80, 0x6E]),
    ]

    @Test(arguments: scenarios) func windowGivesTheTextAFullDecodeGives(
        scenario: WindowScenario
    ) async throws {
        let fixture = try await WindowFixture(scenario.file)
        #expect(fixture.loaded?.detection.encoding == scenario.encoding)
        try fixture.edit(scenario.range, with: scenario.replacement)

        #expect(try await fixture.applyCurrent())
        try fixture.expectViewShowsCurrentVersion()
    }
}
