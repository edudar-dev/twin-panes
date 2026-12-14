import AppKit
import Foundation
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Blocks its first read until `release()`, so a test can change the view while the window
/// is still being read.
private final class GatedReader: ByteReading, Sendable {
    private let base: any ByteReading
    private let gate = DispatchSemaphore(value: 0)
    private let entered: AsyncStream<Void>
    private let enteredContinuation: AsyncStream<Void>.Continuation
    private let hasBlocked = Mutex(false)

    init(_ base: any ByteReading) {
        self.base = base
        (entered, enteredContinuation) = AsyncStream.makeStream()
    }

    var length: UInt64 { base.length }
    func waitUntilReading() async { for await _ in entered { return } }
    func release() { gate.signal() }

    func read(_ range: Range<UInt64>) throws -> Data {
        let shouldBlock = hasBlocked.withLock { blocked in
            defer { blocked = true }
            return !blocked
        }
        if shouldBlock {
            enteredContinuation.yield()
            gate.wait()
        }
        return try base.read(range)
    }
}

private struct FailingReader: ByteReading {
    let length: UInt64
    func read(_ range: Range<UInt64>) throws -> Data {
        throw ByteSourceError.readFailed(offset: range.lowerBound, errno: EIO)
    }
}

private struct ShortReader: ByteReading {
    let length: UInt64
    func read(_ range: Range<UInt64>) throws -> Data { Data() }
}

/// Windows that must not change the view, composition, and a seeded fuzz
/// (D71, docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextModeWindowRefusalTests {
    // MARK: Refusals

    @Test func windowAppliedWhileAnotherLoadSupersededItIsDropped() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        try fixture.edit(6..<7, with: utf8("B"))
        let window = try #require(try fixture.change())
        let gated = GatedReader(fixture.buffer.snapshot())
        let controller = fixture.controller

        let pending = Task { @MainActor in await controller.apply(window, from: gated) }
        await gated.waitUntilReading()
        await controller.load(InMemoryFile(data: Data(utf8("other\n"))))
        gated.release()

        #expect(await pending.value == false)
        #expect(fixture.storageText == "other\n")
    }

    @Test func windowAppliedWhileTheUserTypedIsDropped() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        try fixture.edit(6..<7, with: utf8("B"))
        let window = try #require(try fixture.change())
        let gated = GatedReader(fixture.buffer.snapshot())
        let controller = fixture.controller

        let pending = Task { @MainActor in await controller.apply(window, from: gated) }
        await gated.waitUntilReading()
        fixture.select(0)
        fixture.textView.insertText("T", replacementRange: NSRange(location: 0, length: 0))
        gated.release()

        #expect(await pending.value == false)
        #expect(fixture.storageText == "T" + windowLines)
    }

    @Test func unreadableWindowReturnsFalseAndChangesNothing() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        try fixture.edit(6..<7, with: utf8("B"))
        let window = try #require(try fixture.change())

        let applied = await fixture.controller.apply(
            window, from: FailingReader(length: fixture.buffer.length))

        #expect(!applied)
        #expect(fixture.storageText == windowLines)
    }

    @Test func shortReadReturnsFalseAndChangesNothing() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        try fixture.edit(6..<7, with: utf8("B"))
        let window = try #require(try fixture.change())

        let applied = await fixture.controller.apply(
            window, from: ShortReader(length: fixture.buffer.length))

        #expect(!applied)
        #expect(fixture.storageText == windowLines)
    }

    @Test func windowOffTheLoadedTextReturnsFalseAndChangesNothing() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        let beyondText = UInt64(windowLines.utf8.count)
        let window = TextWindow(
            oldBytes: beyondText..<(beyondText + 5), newBytes: beyondText..<(beyondText + 5))

        let applied = await fixture.controller.apply(window, from: fixture.buffer.snapshot())

        #expect(!applied)
        #expect(fixture.storageText == windowLines)
    }

    @Test func windowInsideACharacterReturnsFalseAndChangesNothing() async throws {
        let fixture = try await WindowFixture(utf8(windowAccented))
        let insideAccent: UInt64 = 4
        let window = TextWindow(
            oldBytes: insideAccent..<6, newBytes: insideAccent..<6)

        let applied = await fixture.controller.apply(window, from: fixture.buffer.snapshot())

        #expect(!applied)
        #expect(fixture.storageText == windowAccented)
    }

    @Test func compositionIsAbandonedBeforeTheWindowIsApplied() async throws {
        let fixture = try await WindowFixture(utf8(windowLines))
        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        fixture.select(0)
        fixture.textView.setMarkedText(
            "ni", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        try fixture.edit(6..<7, with: utf8("B"))

        #expect(try await fixture.applyCurrent())
        #expect(!fixture.textView.hasMarkedText())
        try fixture.expectViewShowsCurrentVersion()
    }

    // MARK: Fuzz

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private static let fuzzSeed: UInt64 = 0x57_1D0
    private static let fuzzRounds = 40
    private static let fuzzPieces: [[UInt8]] = [
        utf8("ab"), utf8("\n"), utf8("\r\n"), utf8("\r"), utf8("\u{E9}"), utf8("\u{1F600}"),
        [0xFF], utf8("line of text"),
    ]

    @Test func randomEditsGiveTheTextAFullDecodeGives() async throws {
        var generator = SeededGenerator(state: Self.fuzzSeed)
        let fixture = try await WindowFixture(utf8(windowAccented + windowLines))
        for round in 0..<Self.fuzzRounds {
            let length = fixture.buffer.length
            let start = UInt64.random(in: 0...length, using: &generator)
            let end = UInt64.random(in: start...min(length, start + 12), using: &generator)
            let piece = Self.fuzzPieces.randomElement(using: &generator) ?? []
            try fixture.edit(start..<end, with: piece)
            guard try fixture.change() != nil else { continue }

            #expect(try await fixture.applyCurrent(), "round \(round)")
            try fixture.expectViewShowsCurrentVersion()
        }
    }
}
