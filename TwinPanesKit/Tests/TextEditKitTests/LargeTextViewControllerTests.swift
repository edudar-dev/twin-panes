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
private let shapingQueue = DispatchQueue(label: "LargeTextViewControllerTests.shaping")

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
        ) { [failsDetection] _, _ in
            if failsDetection.isSet.withLock({ $0 }) {
                throw ByteSourceError.readFailed(offset: 0, errno: EIO)
            }
            return EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        }
        let controller = LargeTextViewController(reader: reader, shapingQueue: shapingQueue)
        controller.view.frame = NSRect(origin: .zero, size: viewSize)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    private func version(_ data: Data = text) throws -> LargeTextVersion {
        let url = folder.appendingPathComponent(UUID().uuidString)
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
}
