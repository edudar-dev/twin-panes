import AppKit
import Foundation
import Synchronization
import Testing
import TwinPanesCore

@testable import TextEditKit

private struct MemoryBytes: ByteReading {
    let data: Data
    var length: UInt64 { UInt64(data.count) }
    func read(_ range: Range<UInt64>) throws -> Data {
        data[Int(range.lowerBound)..<Int(range.upperBound)]
    }
}

private struct UnreadableBytes: ByteReading {
    static let failure = ByteSourceError.readFailed(offset: 0, errno: EIO)
    let length: UInt64 = 4
    func read(_ range: Range<UInt64>) throws -> Data { throw Self.failure }
}

/// Blocks its first read until `release()`, so a test can start a second load while the
/// first is still decoding. Reads run on a dispatch queue, so blocking one is safe.
private final class GatedBytes: ByteReading, Sendable {
    private let base: MemoryBytes
    private let gate = DispatchSemaphore(value: 0)
    private let entered: AsyncStream<Void>
    private let enteredContinuation: AsyncStream<Void>.Continuation
    private let hasBlocked = Mutex(false)

    init(_ data: Data) {
        base = MemoryBytes(data: data)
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

private final class SwitchCount: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}

@MainActor
struct TextModeViewControllerTests {
    /// Two valid multi-byte characters, so detection picks UTF-8 despite the invalid byte.
    static let validPrefix = "éé"
    static let invalidByte: UInt8 = 0xFF
    static let suffix = "b"
    static let mixedBytes = Data(validPrefix.utf8) + Data([invalidByte]) + Data(suffix.utf8)
    static let placeholderUnit = validPrefix.utf16.count
    static let windowSize = NSSize(width: 400, height: 300)

    let controller = TextModeViewController()

    private var storageText: String { controller.textView.textStorage?.string ?? "" }

    private func loadMixedBytes() async {
        await controller.load(MemoryBytes(data: Self.mixedBytes))
    }

    @Test func loadShowsDecodedTextWithAPlaceholderForTheInvalidByte() async {
        await loadMixedBytes()
        #expect(storageText == Self.validPrefix + "\u{FFFD}" + Self.suffix)
    }

    @Test func reloadingTextKeepsTheScrollPosition() async throws {
        let lineCount = 200
        let lines = (0..<lineCount).map { "line \($0)\n" }
        let original = lines.joined()
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = controller
        window.setContentSize(Self.windowSize)
        await controller.load(MemoryBytes(data: Data(original.utf8)))
        window.layoutIfNeeded()
        let middle = lines.prefix(lineCount / 2).joined().utf16.count
        controller.textView.scrollRangeToVisible(NSRange(location: middle, length: 0))
        window.layoutIfNeeded()
        let clipView = try #require(controller.textView.enclosingScrollView?.contentView)
        let scrollPosition = clipView.bounds.origin
        try #require(scrollPosition.y > 0)
        let reloaded = original + "added\n"
        await controller.load(MemoryBytes(data: Data(reloaded.utf8)))
        window.layoutIfNeeded()
        #expect(storageText == reloaded)
        #expect(clipView.bounds.origin == scrollPosition)
    }

    @Test func onlyThePlaceholderHasTheTint() async throws {
        await loadMixedBytes()
        let storage = try #require(controller.textView.textStorage)
        #expect(storage.length > 0)
        for unit in 0..<storage.length {
            let tint = storage.attribute(.backgroundColor, at: unit, effectiveRange: nil)
            let expected =
                unit == Self.placeholderUnit ? TextModeViewController.placeholderBackground : nil
            #expect(tint as? NSColor == expected, "unit \(unit)")
        }
    }

    @Test func loadedMapAnswersTheByteOffsetAfterThePlaceholder() async throws {
        await loadMixedBytes()
        guard case .loaded(let loaded) = controller.loadState else {
            Issue.record("not loaded: \(controller.loadState)")
            return
        }
        let afterPlaceholder = loaded.byteMap.byteOffset(
            forUnit: Self.placeholderUnit + 1, in: storageText as NSString)
        #expect(afterPlaceholder == Self.validPrefix.utf8.count + 1)
    }

    @Test func byteOrderMarkPicksTheEncodingAndStaysOutOfTheText() async {
        let byteOrderMark: [UInt8] = [0xFF, 0xFE]
        let text = "hi"
        let bytes = Data(byteOrderMark) + (text.data(using: .utf16LittleEndian) ?? Data())
        await controller.load(MemoryBytes(data: bytes))
        guard case .loaded(let loaded) = controller.loadState else {
            Issue.record("not loaded: \(controller.loadState)")
            return
        }
        #expect(loaded.detection.encoding == .utf16LittleEndian)
        #expect(storageText == text)
    }

    private func longestLine(of text: String) async -> Int? {
        await controller.load(MemoryBytes(data: Data(text.utf8)))
        guard case .loaded(let loaded) = controller.loadState else { return nil }
        return loaded.longestLineByteCount
    }

    @Test func loadCountsEachKindOfLineEnding() async {
        await controller.load(MemoryBytes(data: Data("a\nb\r\nc\r\nd\re".utf8)))
        guard case .loaded(let loaded) = controller.loadState else {
            Issue.record("not loaded: \(controller.loadState)")
            return
        }
        #expect(loaded.lineEndings == LineEndingCounts(lf: 1, crlf: 2, cr: 1))
    }

    @Test func movingTheSelectionTellsTheOwner() async {
        await loadMixedBytes()
        var changeCount = 0
        controller.onSelectionChange = { changeCount += 1 }
        controller.textView.setSelectedRange(NSRange(location: 1, length: 1))
        #expect(changeCount == 1)
    }

    @Test func longestLineCountsTheUTF8BytesOfTheLongestLine() async {
        #expect(await longestLine(of: "ab\ncdé\nf") == "cdé".utf8.count)
    }

    @Test func longestLineEndsAtCarriageReturnAndCarriageReturnLineFeed() async {
        #expect(await longestLine(of: "a\r\nbbb\rcc") == 3)
    }

    @Test func longestLineOfAFileWithoutLineEndingsIsTheWholeText() async {
        #expect(await longestLine(of: "abcd") == 4)
    }

    @Test func longestLineOfAnEmptyFileIsZero() async {
        #expect(await longestLine(of: "") == 0)
    }

    @Test func viewIsReadOnlyAfterLoading() async {
        await loadMixedBytes()
        #expect(!controller.textView.isEditable)
        #expect(!controller.textView.allowsUndo)
    }

    @Test func substitutionsCheckingAndFindersAreOff() {
        let textView = controller.textView
        #expect(!textView.isContinuousSpellCheckingEnabled)
        #expect(!textView.isGrammarCheckingEnabled)
        #expect(!textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!textView.isAutomaticDashSubstitutionEnabled)
        #expect(!textView.isAutomaticTextReplacementEnabled)
        #expect(!textView.isAutomaticDataDetectionEnabled)
        #expect(!textView.isAutomaticLinkDetectionEnabled)
        #expect(!textView.usesFindBar)
        #expect(!textView.usesFindPanel)
    }

    @Test func linesWrapToTheView() {
        #expect(controller.textView.textContainer?.widthTracksTextView == true)
        #expect(!controller.textView.isHorizontallyResizable)
    }

    @Test func supersededLoadDoesNotReplaceTheNewerText() async {
        let older = GatedBytes(Data("older".utf8))
        let newerText = "newer"
        let olderLoad = Task { await controller.load(older) }
        await older.waitUntilReading()
        await controller.load(MemoryBytes(data: Data(newerText.utf8)))
        older.release()
        await olderLoad.value
        #expect(storageText == newerText)
    }

    @Test func readErrorSurfacesAsTheFailureState() async {
        await controller.load(UnreadableBytes())
        guard case .failed(let error) = controller.loadState else {
            Issue.record("not failed: \(controller.loadState)")
            return
        }
        #expect(error as? ByteSourceError == UnreadableBytes.failure)
    }

    @Test func readErrorEmptiesTheView() async {
        await loadMixedBytes()
        #expect(!storageText.isEmpty)
        await controller.load(UnreadableBytes())
        #expect(storageText.isEmpty)
    }

    @Test func loadingAndDrawingNeverSwitchesToTextKit1() async {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let switches = SwitchCount()
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification,
            object: controller.textView, queue: nil
        ) { _ in switches.add() }
        defer { NotificationCenter.default.removeObserver(observer) }
        window.contentViewController = controller
        await loadMixedBytes()
        window.displayIfNeeded()
        #expect(controller.textView.textLayoutManager != nil)
        #expect(switches.value == 0)
    }
}
