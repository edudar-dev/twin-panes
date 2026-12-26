import AppKit
import Testing

@testable import TextEditKit
@testable import TwinPanesCore

private let lineCount = 200
private let lineByteCount = 5
/// The rows around a byte, the row it is in, then those rows by number.
private let lockInRoundTrips = 3
/// Bounds the wait for a view to move to numbered rows.
private let settleRoundLimit = 50
private let viewSize = NSSize(width: 600, height: 300)
private let shapingQueue = DispatchQueue(label: "LargeTextFollowTests.shaping")

/// The read-only viewer keeping the end of a growing file in view (docs/spec/editors.md#following-a-file).
@Suite(.serialized) @MainActor final class LargeTextFollowTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("LargeTextFollowTests-\(UUID().uuidString)")
    private let url: URL
    private let preparing = DispatchQueue(label: "LargeTextFollowTests.preparing")
    private let indexing = OperationQueue()
    private let lineage = UUID()
    private let history = UUID()

    init() throws {
        url = folder.appendingPathComponent("app.log")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func version(lines: Int, lineage: UUID? = nil) throws -> LargeTextVersion {
        let text = (0..<lines).map { String(format: "%04d\n", $0) }.joined()
        try Data(text.utf8).write(to: url)
        let buffer = EditBuffer(original: try ByteSource(url: url))
        buffer.lineage = lineage ?? self.lineage
        buffer.history = history
        return LargeTextVersion(snapshot: buffer.snapshot(), buffer: buffer, outsideRewrites: 0)
    }

    private func makeController() -> LargeTextViewController {
        let reader = LargeTextReader(
            indexer: BackgroundLineIndexer(queue: indexing), queue: preparing)
        let controller = LargeTextViewController(reader: reader, shapingQueue: shapingQueue)
        controller.view.frame = NSRect(origin: .zero, size: viewSize)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    /// Returns once a reading asked for is indexed and its rows have arrived.
    private func settle(_ controller: LargeTextViewController) async throws {
        await withCheckedContinuation { done in
            preparing.async { DispatchQueue.main.async { done.resume() } }
        }
        await withCheckedContinuation { done in
            indexing.addBarrierBlock { DispatchQueue.main.async { done.resume() } }
        }
        let content = try #require(controller.textView.content)
        for _ in 0..<lockInRoundTrips {
            await withCheckedContinuation { done in content.locate(0) { _ in done.resume() } }
            shapingQueue.sync {}
        }
    }

    private func read(lines: Int, into controller: LargeTextViewController) async throws {
        controller.read(try version(lines: lines), as: .utf8)
        try await settle(controller)
    }

    @Test func aViewAtTheEndStaysThereAsTheTextGrows() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        #expect(controller.textView.isAtTextEnd)
        let content = controller.textView.content as AnyObject
        let before = try #require(controller.textView.viewport?.topByte)

        try await read(lines: lineCount * 2, into: controller)

        #expect(controller.textView.content as AnyObject === content)
        #expect(controller.textView.isAtTextEnd)
        let after = try #require(controller.textView.viewport?.topByte)
        #expect(after == before + UInt64(lineCount * lineByteCount))
    }

    @Test func aResizedViewKeepsFollowing() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)

        controller.view.setFrameSize(NSSize(width: viewSize.width, height: viewSize.height / 2))
        controller.view.layoutSubtreeIfNeeded()
        #expect(controller.textView.isAtTextEnd)
        try await read(lines: lineCount * 2, into: controller)

        #expect(controller.textView.isAtTextEnd)
    }

    @Test func scrollingAwayHoldsThePosition() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        let top = controller.textView.viewport?.topByte

        try await read(lines: lineCount * 2, into: controller)

        #expect(!controller.textView.isAtTextEnd)
        #expect(controller.textView.viewport?.topByte == top)

        controller.scrollToEnd()
        try await settle(controller)
        try await read(lines: lineCount * 3, into: controller)
        #expect(controller.textView.isAtTextEnd)
    }

    @Test func anAppendReadyAsTheViewScrollsAwayKeepsThePlace() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        // On numbered rows, so that the place scrolled to has a number before it loads.
        for _ in 0..<settleRoundLimit where controller.textView.viewport?.scroll.topRow == nil {
            try await settle(controller)
        }

        controller.read(try version(lines: lineCount * 2), as: .utf8)
        // Read and waiting for the main actor, so it arrives before anything the scroll
        // queues: the ordering that loses the place if the scroll isn't seen at once.
        preparing.sync {}
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        // By number: the rows scrolled to are not loaded yet to say which byte is on top.
        let top = try #require(controller.textView.viewport?.scroll.topRow)
        try await settle(controller)

        #expect(!controller.textView.isAtTextEnd)
        #expect(controller.textView.viewport?.scroll.topRow == top)
    }

    @Test func aTextReadAfreshAsTheViewScrollsAwayKeepsThePlace() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)

        // Among the rows already loaded, so that the place left has a byte to read again at.
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight / 2) }
        controller.textView.onUserNavigation?()
        let top = try #require(controller.textView.viewport?.topByte)
        // Another lineage blanks the view, which must not happen before the scroll is seen.
        controller.read(try version(lines: lineCount * 2, lineage: UUID()), as: .utf8)
        try await settle(controller)

        #expect(!controller.textView.isAtTextEnd)
        #expect(controller.textView.viewport?.topByte == top)
    }

    /// Scrolls a followed view away from the end to rows not read yet, and says which byte
    /// is then on top.
    private func scrollPastTheLoadedRows(
        of controller: LargeTextViewController
    ) async throws
        -> UInt64
    {
        // On numbered rows, where a row says no byte until it is read.
        for _ in 0..<settleRoundLimit where controller.textView.viewport?.scroll.topRow == nil {
            try await settle(controller)
        }
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        let viewport = try #require(controller.textView.viewport)
        try #require(viewport.visibleRows.first.flatMap(\.self) == nil)
        return try #require(viewport.scroll.topRow) * UInt64(lineByteCount)
    }

    @Test func aTextReadAfreshRightAfterALongScrollOpensWhereScrolledTo() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        let top = try await scrollPastTheLoadedRows(of: controller)

        controller.read(try version(lines: lineCount * 2, lineage: UUID()), as: .utf8)
        try await settle(controller)

        #expect(controller.textView.viewport?.topByte == top)
    }

    @Test func aTopRowAnsweredAfterTheTextOpensAndGrowsIsStillScrolledTo() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        let top = try await scrollPastTheLoadedRows(of: controller)
        let left = try #require(controller.textView.content as? LargeTextContent)
        let next = UUID()

        left.rowQueue.suspend()
        controller.read(try version(lines: lineCount * 2, lineage: next), as: .utf8)
        try await settle(controller)
        controller.read(try version(lines: lineCount * 3, lineage: next), as: .utf8)
        try await settle(controller)
        left.rowQueue.resume()
        await withCheckedContinuation { done in
            left.rowQueue.async { DispatchQueue.main.async { done.resume() } }
        }

        #expect(controller.textView.viewport?.topByte == top)
    }

    @Test func aPlaceSetAfterALongScrollAndAFreshReadIsKept() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        _ = try await scrollPastTheLoadedRows(of: controller)

        controller.read(try version(lines: lineCount * 2, lineage: UUID()), as: .utf8)
        controller.showSelection(0..<4)
        try await settle(controller)

        #expect(controller.textView.viewport?.topByte == 0)
    }

    @Test func aScrollWhileATextIsReadAfreshKeepsAPausedPlace() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        let top = try #require(controller.textView.viewport?.topByte)

        // Held, so that the scroll is looked at while the view is blank.
        preparing.suspend()
        controller.read(try version(lines: lineCount * 2, lineage: UUID()), as: .utf8)
        controller.textView.onUserNavigation?()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        preparing.resume()
        try await settle(controller)

        #expect(!controller.textView.isAtTextEnd)
        #expect(controller.textView.viewport?.topByte == top)
    }

    @Test func enlargingAPausedViewUntilTheEndShowsResumesFollowing() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: 30, into: controller)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        #expect(!controller.scrollToEndButton.isHidden)

        controller.view.setFrameSize(NSSize(width: viewSize.width, height: 900))
        controller.view.layoutSubtreeIfNeeded()

        #expect(controller.scrollToEndButton.isHidden)
    }

    @Test func theButtonTakesAPausedViewBackToTheEnd() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        #expect(controller.scrollToEndButton.isHidden)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        #expect(!controller.scrollToEndButton.isHidden)
        expectAtBottom(controller.scrollToEndButton, of: controller.textView)

        controller.scrollToEndButton.performClick(nil)
        try await settle(controller)

        #expect(controller.scrollToEndButton.isHidden)
        #expect(controller.textView.isAtTextEnd)
        try await read(lines: lineCount * 2, into: controller)
        #expect(controller.textView.isAtTextEnd)
    }

    @Test func appendedRowsAreMarkedAndAReplacementIsNot() async throws {
        let controller = makeController()
        let overlay = controller.textView.newRows.overlay
        controller.textView.newRows.isAttended = { _ in false }
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        #expect(overlay.tintLayers.isEmpty)

        try await read(lines: lineCount + 2, into: controller)
        #expect(
            overlay.tintLayers.first?.frame.height == CGFloat(2 * controller.textView.rowHeight))

        let buffer = EditBuffer(original: try ByteSource(url: url))
        controller.read(
            LargeTextVersion(snapshot: buffer.snapshot(), buffer: buffer, outsideRewrites: 0),
            as: .utf8)
        try await settle(controller)
        #expect(overlay.tintLayers.isEmpty)
    }

    @Test func aReplacedTextIsShownFromItsEnd() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        let text = Data((0..<lineCount).map { String(format: "r%03d\n", $0) }.joined().utf8)
        try text.write(to: url)
        let buffer = EditBuffer(original: try ByteSource(url: url))
        controller.read(
            LargeTextVersion(snapshot: buffer.snapshot(), buffer: buffer, outsideRewrites: 0),
            as: .utf8)
        try await settle(controller)
        #expect(controller.textView.isAtTextEnd)

        let grown = try FileHandle(forWritingTo: url)
        try grown.seekToEnd()
        try grown.write(contentsOf: text)
        try grown.close()
        let longer = EditBuffer(original: try ByteSource(url: url))
        longer.lineage = buffer.lineage
        longer.history = buffer.history
        controller.read(
            LargeTextVersion(snapshot: longer.snapshot(), buffer: longer, outsideRewrites: 0),
            as: .utf8)
        try await settle(controller)
        #expect(controller.textView.isAtTextEnd)
    }

    @Test func choosingAnEncodingKeepsFollowing() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        let place = controller.place
        controller.read(try version(lines: lineCount), as: .windowsLatin1)
        controller.place = place
        try await settle(controller)

        controller.read(try version(lines: lineCount * 2), as: .windowsLatin1)
        try await settle(controller)

        #expect(controller.textView.isAtTextEnd)
    }

    @Test func aFindMatchHoldsTheViewAsTheTextGrows() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        controller.selectSearchMatch(0..<4)
        try await settle(controller)

        try await read(lines: lineCount * 2, into: controller)

        #expect(controller.textView.viewport?.topByte == 0)
    }

    /// The first append after a save starts a new lineage, but the file is the same.
    @Test func anAppendReadAfreshKeepsAPausedPlace() async throws {
        let controller = makeController()
        controller.followsEnd = true
        try await read(lines: lineCount, into: controller)
        controller.textView.viewport?.move { $0.scroll(by: -$0.viewHeight * 2) }
        controller.textView.onUserNavigation?()
        try await settle(controller)
        let top = controller.textView.viewport?.topByte

        controller.read(try version(lines: lineCount * 2, lineage: UUID()), as: .utf8)
        try await settle(controller)

        #expect(controller.textView.viewport?.topByte == top)
    }
}
