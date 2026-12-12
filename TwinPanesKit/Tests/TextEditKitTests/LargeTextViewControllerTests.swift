import AppKit
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

/// Lines of equal length, so that a line's first byte follows from its number.
private let lineByteCount: UInt64 = 5
private let lineCount: UInt64 = 200
private let text = Data((0..<lineCount).map { String(format: "%04d\n", $0) }.joined().utf8)
private let viewSize = NSSize(width: 600, height: 300)
private let selected: Range<UInt64> = 20 * lineByteCount..<22 * lineByteCount
private let top = 18 * lineByteCount
private let scrolledRows: UInt64 = 3
private let farLine = 101
private let farColumn = 3
private let farLineStart = UInt64(farLine - 1) * lineByteCount
/// The rows around a byte, the row it is in, then those rows by number.
private let lockInRoundTrips = 3
private let shapingQueue = DispatchQueue(label: "LargeTextViewControllerTests.shaping")

/// What drops a Go to Line still waited for.
enum LineJumpEnd: CaseIterable, Sendable {
    case click, anotherReading, stop, placeSet
}

@Suite @MainActor final class LargeTextViewControllerTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("LargeTextViewControllerTests-\(UUID().uuidString)")
    private let preparing = DispatchQueue(label: "LargeTextViewControllerTests.preparing")
    private let indexing = OperationQueue()
    private let failsDetection = Flag()

    private final class Flag: Sendable {
        let isSet = Mutex(false)
    }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func makeController() -> LargeTextViewController {
        let reader = LargeTextReader(
            indexer: BackgroundLineIndexer(queue: indexing), queue: preparing
        ) { [failsDetection] _, encoding in
            if failsDetection.isSet.withLock({ $0 }) {
                throw ByteSourceError.readFailed(offset: 0, errno: EIO)
            }
            return EncodingDetection(encoding: encoding ?? .utf8, byteOrderMarkLength: 0)
        }
        let controller = LargeTextViewController(reader: reader, shapingQueue: shapingQueue)
        controller.view.frame = NSRect(origin: .zero, size: viewSize)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    private func version(_ data: Data = text) throws -> LargeTextVersion {
        try version(at: folder.appendingPathComponent(UUID().uuidString), holding: data)
    }

    private func version(at url: URL, holding data: Data) throws -> LargeTextVersion {
        try data.write(to: url)
        let buffer = EditBuffer(original: try ByteSource(url: url))
        return LargeTextVersion(snapshot: buffer.snapshot(), buffer: buffer, outsideRewrites: 0)
    }

    /// Returns once a reading asked for has reached the main actor.
    private func prepared() async {
        await withCheckedContinuation { done in
            preparing.async { DispatchQueue.main.async { done.resume() } }
        }
    }

    private func settle() async {
        await prepared()
        await withCheckedContinuation { done in
            indexing.addBarrierBlock { DispatchQueue.main.async { done.resume() } }
        }
    }

    /// Returns once the rows asked of the content so far have arrived.
    private func answered(_ controller: LargeTextViewController) async throws {
        let content = try #require(controller.textView.content)
        await withCheckedContinuation { done in
            content.locate(0) { _ in done.resume() }
        }
    }

    @Test func selectingASearchMatchRevealsItsColumn() async throws {
        let prefixLength = 2_000
        let prefix = String(repeating: "a", count: prefixLength)
        let controller = makeController()
        controller.read(try version(Data((prefix + "needle").utf8)), as: nil)
        await settle()
        let start = UInt64(prefixLength)
        controller.selectSearchMatch(start..<(start + UInt64("needle".utf8.count)))
        for _ in 0..<lockInRoundTrips {
            try await answered(controller)
            shapingQueue.sync {}
            await prepared()
        }
        #expect(controller.textView.horizontalOffset > 0)
    }

    @Test(arguments: [TextEncoding.utf8, .utf16LittleEndian])
    func selectionForFindEndsAtACompleteCharacter(encoding: TextEncoding) async throws {
        let unitBytes = encoding == .utf8 ? 1 : 2
        let prefix = String(repeating: "a", count: SearchPattern.maxLength / unitBytes - 1)
        let input = prefix + "😀"
        let bytes = try #require(input.data(using: encoding.foundationEncoding))
        let controller = makeController()
        controller.read(try version(bytes), as: encoding)
        await settle()
        controller.place = LargeTextPlace(selectedBytes: 0..<UInt64(bytes.count), topByte: 0)
        let result: String = try await withCheckedThrowingContinuation { done in
            controller.selectedTextForFind { done.resume(with: $0) }
        }
        #expect(result == prefix)
        _ = try SearchPattern.text(result, encoding: encoding)
    }

    @Test func theHostsSettingsReachTheBanner() {
        let controller = makeController()
        var asked = 0
        controller.readOnlyReason = .lineTooLong
        controller.canSave = true
        controller.onSwitchToHex = { asked += 1 }
        controller.banner.button.performClick(nil)
        #expect(controller.banner.reason == .lineTooLong)
        #expect(controller.banner.canSave)
        #expect(asked == 1)
    }

    @Test func theTextFillsTheViewBelowTheBanner() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        #expect(controller.textView.content != nil)
        #expect(controller.textView.frame.width == viewSize.width)
        #expect(controller.textView.frame.minY == 0)
        #expect(controller.textView.frame.maxY == controller.banner.frame.minY)
        #expect(controller.banner.frame.maxY == viewSize.height)
    }

    @Test func nothingOfTheLastTextShowsWhileAnotherIsMade() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        preparing.suspend()
        controller.read(try version(), as: nil)
        #expect(controller.textView.content == nil)
        preparing.resume()
        await settle()
        #expect(controller.textView.content != nil)
    }

    @Test func anotherReadingKeepsTheSelectionAndTheTop() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        // Anchor after head, as a drag upwards leaves it.
        let selection = VirtualTextSelection(
            anchor: selected.upperBound, head: selected.lowerBound)
        controller.textView.selection = selection
        controller.textView.viewport?.move { $0.jump(toByte: top) }
        controller.read(try version(), as: nil)
        await settle()
        #expect(controller.textView.selection == selection)
        #expect(controller.place.topByte == top)
    }

    @Test func theTopRowScrolledToIsTheOneKept() async throws {
        let controller = makeController()
        let version = try version()
        controller.read(version, as: nil)
        await settle()
        // An unchanged text opens indexed, so on exact rows.
        controller.read(version, as: nil)
        await prepared()
        try await answered(controller)
        let rowHeight = controller.textView.rowHeight
        controller.textView.viewport?.move { $0.scroll(by: Double(scrolledRows) * rowHeight) }
        preparing.suspend()
        controller.read(version, as: nil)
        #expect(controller.place.topByte == scrolledRows * lineByteCount)
        preparing.resume()
    }

    @Test func aPlaceSetBeforeTheTextIsReadIsWhereItOpens() async throws {
        let controller = makeController()
        let place = LargeTextPlace(selectedBytes: selected, topByte: top)
        controller.place = place
        #expect(controller.place == place)
        controller.read(try version(), as: nil)
        await settle()
        #expect(controller.textView.selectedBytes == selected)
        #expect(controller.place == place)
    }

    @Test func aPlaceSetOnAShownTextMovesIt() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        controller.place = LargeTextPlace(selectedBytes: selected, topByte: top)
        #expect(controller.textView.selectedBytes == selected)
        #expect(controller.place.topByte == top)
    }

    @Test func aShorterTextCutsThePlaceToItself() async throws {
        let controller = makeController()
        controller.place = LargeTextPlace(selectedBytes: selected, topByte: top)
        let shortLength = selected.lowerBound + 1
        controller.read(try version(text.prefix(Int(shortLength))), as: nil)
        await settle()
        #expect(controller.textView.selectedBytes == selected.lowerBound..<shortLength)
        #expect(controller.place.topByte <= shortLength)
    }

    @Test func aFailedReadingKeepsThePlaceForTheNext() async throws {
        let controller = makeController()
        let place = LargeTextPlace(selectedBytes: selected, topByte: top)
        controller.place = place
        let version = try version()
        failsDetection.isSet.withLock { $0 = true }
        controller.read(version, as: nil)
        await settle()
        #expect(controller.textView.content == nil)
        failsDetection.isSet.withLock { $0 = false }
        controller.read(version, as: nil)
        await settle()
        #expect(controller.place == place)
    }

    /// Returns once the status lookups asked of the content have answered.
    private func lookedUp(_ controller: LargeTextViewController) async throws {
        let content = try #require(controller.textView.content as? LargeTextContent)
        for _ in 0..<2 {
            await withCheckedContinuation { done in
                content.caretReport(selecting: 0..<0) { _ in done.resume() }
            }
        }
    }

    @Test func theStatusDescribesTheTextAndTheSelection() async throws {
        let controller = makeController()
        var changes = 0
        controller.onStatusChange = { changes += 1 }
        controller.read(try version(), as: nil)
        await settle()
        controller.textView.select(selected)
        try await lookedUp(controller)
        let status = controller.status
        #expect(status.position == .known(line: 21, column: 1, isColumnTruncated: false))
        #expect(
            status.selection
                == LargeTextStatus.Selection(
                    byteCount: UInt64(selected.count), characterCount: selected.count))
        #expect(status.encoding == .utf8)
        #expect(status.lineEndings == LineEndingCounts(lf: Int(lineCount)))
        #expect(status.indexingFraction == nil)
        #expect(status.readFailure == nil)
        #expect(changes > 0)
    }

    @Test func theStatusFollowsTheIndexing() async throws {
        let controller = makeController()
        indexing.isSuspended = true
        controller.read(try version(), as: nil)
        await prepared()
        controller.textView.select(selected)
        #expect(controller.status.position == .pending)
        #expect(controller.status.indexingFraction == 0)
        #expect(controller.status.lineEndings == nil)
        indexing.isSuspended = false
        await settle()
        try await lookedUp(controller)
        #expect(controller.status.position == .known(line: 21, column: 1, isColumnTruncated: false))
        #expect(controller.status.indexingFraction == nil)
    }

    @Test func aRefusedCopyShowsUntilTheSelectionChanges() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        let refusal = VirtualTextCopyRefusal.failed(message: "no")
        controller.textView.onCopyRefusal?(refusal)
        #expect(controller.status.copyRefusal == refusal)
        controller.textView.select(selected)
        #expect(controller.status.copyRefusal == nil)
    }

    @Test func aReadFailureShowsUntilTheTextIsReadAgain() async throws {
        let controller = makeController()
        let version = try version()
        failsDetection.isSet.withLock { $0 = true }
        controller.read(version, as: nil)
        await settle()
        #expect(controller.status.readFailure != nil)
        failsDetection.isSet.withLock { $0 = false }
        controller.read(version, as: nil)
        #expect(controller.status == LargeTextStatus())
        await settle()
        #expect(controller.status.readFailure == nil)
        controller.textView.onReadFailure?(ByteSourceError.readFailed(offset: 0, errno: EIO))
        #expect(controller.status.readFailure != nil)
    }

    @Test func anIndexingFailureEndsTheProgress() async throws {
        let controller = makeController()
        let url = folder.appendingPathComponent(UUID().uuidString)
        let version = try version(at: url, holding: text)
        try Data().write(to: url)
        controller.read(version, as: nil)
        await settle()
        #expect(controller.status.readFailure != nil)
        #expect(controller.status.indexingFraction == nil)
    }

    @Test func aFailedLookupIsReported() async throws {
        let controller = makeController()
        let url = folder.appendingPathComponent(UUID().uuidString)
        controller.read(try version(at: url, holding: text), as: nil)
        await settle()
        try await lookedUp(controller)
        try Data().write(to: url)
        controller.textView.select(selected)
        try await lookedUp(controller)
        #expect(controller.status.readFailure != nil)
        #expect(controller.status.position == nil)
    }

    @Test func stoppingEndsTheIndexing() async throws {
        let controller = makeController()
        indexing.isSuspended = true
        controller.read(try version(), as: nil)
        await prepared()
        controller.stop()
        indexing.isSuspended = false
        await settle()
        #expect(controller.textView.content?.extent.isComplete == false)
    }

    /// A controller whose text has been read but not indexed.
    private func unindexed(_ version: LargeTextVersion) async -> LargeTextViewController {
        let controller = makeController()
        indexing.isSuspended = true
        controller.read(version, as: nil)
        await prepared()
        return controller
    }

    private func indexAll(_ controller: LargeTextViewController) async throws {
        indexing.isSuspended = false
        await settle()
        try await lookedUp(controller)
    }

    @Test func goToLineShowsAnIndexedLineByItsNumber() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        controller.goToLine(LineColumn(line: farLine, column: farColumn))
        #expect(controller.status.awaitedLine == nil)
        try await lookedUp(controller)
        for _ in 0..<lockInRoundTrips { try await answered(controller) }
        let caret = farLineStart + UInt64(farColumn - 1)
        #expect(controller.textView.selection == .caret(at: caret))
        let shown = controller.textView.viewport?.visibleRows.first.flatMap(\.self)
        #expect(shown?.label == .line(UInt64(farLine)))
    }

    @Test func goToLineGivesTheTextTheKeyboardAtOnce() async throws {
        let controller = await unindexed(try version())
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: viewSize), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        controller.goToLine(LineColumn(line: farLine))
        #expect(window.firstResponder === controller.textSurface)
        indexing.isSuspended = false
    }

    @Test func aLineNotYetIndexedIsJumpedToOnceItIs() async throws {
        let controller = await unindexed(try version())
        controller.goToLine(LineColumn(line: farLine))
        #expect(controller.status.awaitedLine == farLine)
        try await indexAll(controller)
        #expect(controller.status.awaitedLine == nil)
        #expect(controller.textView.selection == .caret(at: farLineStart))
    }

    @Test func aLinePastTheLastEndsOnTheLast() async throws {
        let controller = await unindexed(try version())
        controller.goToLine(LineColumn(line: .max))
        try await indexAll(controller)
        #expect(controller.textView.selection == .caret(at: UInt64(text.count)))
    }

    @Test func aJumpAskedWhileTheTextIsOpenedWaitsForIt() async throws {
        let controller = makeController()
        let version = try version()
        failsDetection.isSet.withLock { $0 = true }
        controller.read(version, as: nil)
        await settle()
        failsDetection.isSet.withLock { $0 = false }
        preparing.suspend()
        controller.read(version, as: nil)
        controller.goToLine(LineColumn(line: farLine))
        #expect(controller.status.awaitedLine == farLine)
        preparing.resume()
        await settle()
        try await lookedUp(controller)
        #expect(controller.textView.selection == .caret(at: farLineStart))
    }

    @Test(arguments: LineJumpEnd.allCases)
    func aWaitedForJumpIsDropped(by end: LineJumpEnd) async throws {
        let version = try version()
        let controller = await unindexed(version)
        controller.goToLine(LineColumn(line: farLine))
        switch end {
        case .click:
            // A click selects only a row that has arrived and been shaped.
            try await answered(controller)
            shapingQueue.sync {}
            // In the gutter, so it selects the first row.
            controller.textView.pointerDown(at: .zero, clickCount: 1, extendsSelection: false)
            #expect(controller.textView.selection.head == lineByteCount)
        case .anotherReading: controller.read(version, as: .isoLatin1)
        case .stop: controller.stop()
        case .placeSet: controller.place = LargeTextPlace(selectedBytes: 0..<0, topByte: 0)
        }
        #expect(controller.status.awaitedLine == nil)
        let left = controller.textView.selection
        try await indexAll(controller)
        #expect(controller.textView.selection == left)
    }

    @Test func aClickDropsAJumpBeingLookedUp() async throws {
        let controller = makeController()
        controller.read(try version(), as: nil)
        await settle()
        controller.goToLine(LineColumn(line: farLine))
        controller.textView.pointerDown(at: .zero, clickCount: 1, extendsSelection: false)
        try await lookedUp(controller)
        #expect(controller.textView.selection.head < farLineStart)
    }

    @Test func aFailedIndexingDropsAJumpPastIt() async throws {
        let url = folder.appendingPathComponent(UUID().uuidString)
        let version = try version(at: url, holding: text)
        try Data().write(to: url)
        let controller = await unindexed(version)
        controller.goToLine(LineColumn(line: farLine))
        #expect(controller.status.awaitedLine == farLine)
        try await indexAll(controller)
        #expect(controller.status.awaitedLine == nil)
        #expect(controller.status.readFailure != nil)
        #expect(controller.textView.selection == .caret(at: 0))
    }

    @Test func aTextThatCannotBeOpenedDropsTheJump() async throws {
        let controller = makeController()
        failsDetection.isSet.withLock { $0 = true }
        controller.read(try version(), as: nil)
        controller.goToLine(LineColumn(line: farLine))
        await settle()
        #expect(controller.status.awaitedLine == nil)
        controller.goToLine(LineColumn(line: farLine))
        #expect(controller.status.awaitedLine == nil)
    }
}
