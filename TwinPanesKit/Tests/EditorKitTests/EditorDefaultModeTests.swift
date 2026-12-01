import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

/// The pure rule behind the mode a new tab starts in (docs/plans/M9a.md, D-f).
@Suite struct EditorDefaultModeRuleTests {
    static let byteLimit = TextModeLimits.fileByteCount
    static let lineLimit = TextModeLimits.lineByteCount
    static let smallFile: UInt64 = 100

    func mode(
        isTextType: Bool = true, byteCount: UInt64 = smallFile, longestLine: Int = 80
    ) -> EditorMode {
        EditorMode.defaultMode(
            isTextType: isTextType, byteCount: byteCount, longestLineByteCount: longestLine)
    }

    @Test func aTextTypeWithinTheLimitsIsText() {
        #expect(mode() == .text)
    }

    @Test func aNonTextTypeIsHex() {
        #expect(mode(isTextType: false) == .hex)
    }

    @Test func anEmptyTextFileIsText() {
        #expect(mode(byteCount: 0, longestLine: 0) == .text)
    }

    @Test func aFileOfExactlyTheSizeLimitIsText() {
        #expect(mode(byteCount: Self.byteLimit) == .text)
    }

    @Test func aFileOverTheSizeLimitIsHex() {
        #expect(mode(byteCount: Self.byteLimit + 1) == .hex)
    }

    @Test func aLineOfExactlyTheLineLimitIsText() {
        #expect(mode(longestLine: Self.lineLimit) == .text)
    }

    @Test func aLineOverTheLineLimitIsHex() {
        #expect(mode(longestLine: Self.lineLimit + 1) == .hex)
    }

    @Test func textIsLoadedOnlyUpToTheSizeLimit() {
        #expect(EditorMode.mayLoadText(byteCount: Self.byteLimit))
        #expect(!EditorMode.mayLoadText(byteCount: Self.byteLimit + 1))
    }
}

/// A new tab opens in its default mode once the text has loaded.
@MainActor
@Suite(.serialized) struct EditorDefaultModeTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorDefaultModeTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func makeItem(_ name: String, _ bytes: Data) throws -> EditorItem {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return try EditorItem(url: url)
    }

    func openedInDefaultMode(_ item: EditorItem) async -> EditorItem {
        item.openInDefaultMode()
        await item.finishTextLoad()
        return item
    }

    @Test func aTextFileOpensInText() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("a.txt", Data("hello\n".utf8)))
        #expect(item.mode == .text)
        #expect(item.preferredFirstResponder === item.textView)
        #expect(item.textView?.string == "hello\n")
    }

    @Test func aBinaryTypeOpensInHex() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("a.bin", Data("hello\n".utf8)))
        #expect(item.mode == .hex)
        #expect(item.controller.textController == nil)
    }

    @Test func aFileWithoutAKnownTypeOpensInHex() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("noextension", Data("hello\n".utf8)))
        #expect(item.mode == .hex)
    }

    @Test func anEmptyTextFileOpensInText() async throws {
        defer { cleanUp() }
        let item = await openedInDefaultMode(try makeItem("empty.txt", Data()))
        #expect(item.mode == .text)
    }

    @Test func aLineWithinTheLimitOpensInText() async throws {
        defer { cleanUp() }
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount)
        let item = await openedInDefaultMode(try makeItem("limit.txt", line + Data("\nb".utf8)))
        #expect(item.mode == .text)
    }

    @Test func aLineOverTheLimitOpensInHex() async throws {
        defer { cleanUp() }
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1)
        let item = await openedInDefaultMode(try makeItem("long.txt", line))
        #expect(item.mode == .hex)
    }

    @Test func aFileOverTheSizeLimitNeverStartsTheTextLoad() async throws {
        defer { cleanUp() }
        let item = try makeItem("big.txt", Data())
        let handle = try FileHandle(forWritingTo: item.url)
        try handle.truncate(atOffset: TextModeLimits.fileByteCount + 1)
        try handle.close()
        let reopened = try EditorItem(url: item.url)
        let opened = await openedInDefaultMode(reopened)
        #expect(opened.mode == .hex)
        #expect(opened.textLoad == nil)
        #expect(opened.controller.textController == nil)
    }

    @Test func aSwitchBeforeTheLoadFinishesIsNotOverridden() async throws {
        defer { cleanUp() }
        let item = try makeItem("a.txt", Data("hello\n".utf8))
        item.openInDefaultMode()
        item.setMode(.text)
        item.setMode(.hex)
        await item.finishTextLoad()
        #expect(item.mode == .hex)
    }
}
