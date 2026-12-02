import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct TextTreeDiffTests {
    let fixture = try! DiffFixture()
    static let lines = Array("aaa\nbbb\nccc\nddd\n".utf8)

    /// The change from the file's bytes to what `edit` makes of them, after checking it.
    func change(
        _ bytes: [UInt8], encoding: TextEncoding = .utf8, bom: Int = 0,
        limit: UInt64 = TextTreeDiff.cheapWindowByteCount, _ edit: (EditBuffer) throws -> Void
    ) throws -> TextChange {
        let buffer = try fixture.buffer(bytes)
        let old = buffer.snapshot()
        try edit(buffer)
        let diff = TextTreeDiff(
            encoding: encoding, byteOrderMarkLength: bom, cheapWindowByteCount: limit)
        let result = try diff.change(from: old, to: buffer.snapshot())
        if result != .decodeAgain {
            try DiffOracle(encoding: encoding, byteOrderMarkLength: UInt64(bom)).verify(
                result, from: old, to: buffer.snapshot())
        }
        return result
    }

    func window(_ old: Range<UInt64>, _ new: Range<UInt64>) -> TextChange {
        .window(TextWindow(oldBytes: old, newBytes: new))
    }

    @Test func sameVersionHasNoChange() throws {
        #expect(try change(Self.lines) { _ in } == .none)
    }

    @Test func emptyFileBothSidesHasNoChange() throws {
        #expect(try change([]) { _ in } == .none)
    }

    @Test func differentSplitsOfTheSameBytesHaveNoChange() throws {
        let buffer = try fixture.buffer(Self.lines)
        let (head, tail) = buffer.tree.split(at: 5)
        let resplit = EditSnapshot(tree: head.appending(tail), original: buffer.original, add: nil)
        let diff = TextTreeDiff(encoding: .utf8, byteOrderMarkLength: 0)
        #expect(resplit.tree.pieceCount == 2)
        #expect(try diff.change(from: buffer.snapshot(), to: resplit) == .none)
    }

    @Test func fillingAnEmptyFileDecodesAllOfIt() throws {
        let result = try change([]) { try $0.replace(0..<0, with: Data("hi\n".utf8)) }
        #expect(result == window(0..<0, 0..<3))
    }

    @Test func replacementInTheMiddleWidensToItsLine() throws {
        let result = try change(Self.lines) { try $0.replace(5..<6, with: Data("XY".utf8)) }
        #expect(result == window(4..<8, 4..<9))
    }

    @Test func replacementAtTheStartWidensToItsLine() throws {
        #expect(
            try change(Self.lines) { try $0.replace(0..<1, with: Data("Z".utf8)) }
                == window(0..<4, 0..<4))
    }
}
