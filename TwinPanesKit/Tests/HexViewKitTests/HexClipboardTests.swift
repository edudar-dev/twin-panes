import AppKit
import Testing

@testable import HexViewKit

enum ClipboardDestinationChange: CaseIterable, Sendable {
    case selection, column, mode, content, source, focus, encoding, startup
}

@MainActor
@Suite(.serialized) struct HexClipboardTests {
    static let fileLength = 32
    let source = FakeHexSource(count: fileLength)
    let spy = DelegateSpy()
    let view = HexView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
    let clipboard = PrivatePasteboard()
    init() {
        view.pasteboard = clipboard.pasteboard
        source.cached = true
        spy.source = source
        view.dataSource = source
        view.delegate = spy
    }

    @Test(arguments: [false, true]) func pasteUsesTheModeAndStartsANewUndoStep(
        insertMode: Bool
    ) async {
        view.isInsertMode = insertMode
        view.select(5..<8)
        await view.pasteString("AB CD")?.value
        #expect(source.data[5..<7] == Data([0xAB, 0xCD]))
        #expect(source.length == (insertMode ? Self.fileLength - 1 : Self.fileLength))
        #expect(spy.requests.first?.range == (insertMode ? 5..<8 : 5..<7))
        #expect(spy.requests.first?.kind == .clipboard && view.selection.cursor == 7)
    }

    @Test(arguments: [1, 3]) func insertPasteReplacesASelectionExtendedFromTheEnd(
        count: UInt64
    ) async {
        view.isInsertMode = true
        view.moveToEndOfDocument(nil)
        for _ in 0..<count { view.moveLeftAndModifySelection(nil) }
        let end = source.length
        await view.pasteString("CD")?.value
        #expect(spy.requests.map(\.range) == [(end - count)..<end])
        #expect(source.data.last == 0xCD && source.length == end - count + 1)
        #expect(view.selection.range == source.length..<source.length)
    }

    @Test(arguments: [1, 3]) func insertCopyAndCutTakeOnlyTheSelectedBytes(
        count: UInt64
    ) async {
        view.isInsertMode = true
        view.go(to: 5)
        for _ in 0..<count { view.moveRightAndModifySelection(nil) }
        let copied = count == 1 ? "05" : "05 06 07"
        view.copySelection(as: .hex)
        #expect(clipboard.pasteboard.string(forType: .string) == copied)
        clipboard.pasteboard.clearContents()
        await view.cutSelection()?.value
        #expect(clipboard.pasteboard.string(forType: .string) == copied)
        #expect(spy.requests.map(\.range) == [5..<(5 + count)])
    }

    @Test func malformedUnencodableAndOverrunningPastesChangeNothing() async {
        let before = source.data
        await view.pasteString("ABC")?.value
        view.insertTab(nil)
        await view.pasteString("é")?.value
        view.moveToEndOfDocument(nil)
        await view.pasteString("AB")?.value
        #expect(source.data == before && spy.requests.isEmpty)
        #expect(spy.clipboardFailures.count == 3)
    }

    @Test(arguments: [false, true]) func cutCopiesBeforeChangingBytes(insertMode: Bool) async {
        view.isInsertMode = insertMode
        view.select(5..<8)
        var copied: String?
        spy.beforeApplying = { copied = clipboard.pasteboard.string(forType: .string) }
        await view.cutSelection()?.value
        #expect(copied == "05 06 07")
        #expect(source.data[5] == (insertMode ? 8 : 0))
        #expect(source.length == (insertMode ? Self.fileLength - 3 : Self.fileLength))
    }

    @Test(arguments: ClipboardDestinationChange.allCases)
    func pendingPasteRefusesChangedDestinationsAndOtherClipboardJobs(
        change: ClipboardDestinationChange
    ) async {
        let gate = ClipboardGate()
        view.parsePaste = { text, format in
            await gate.pause()
            return try HexPasteParser.parse(text, as: format)
        }
        let job = view.pasteString("AA")
        if change == .startup { view.moveRight(nil) }
        await gate.waitUntilStarted()
        for action in [#selector(HexView.cut(_:)), #selector(HexView.paste(_:))] {
            #expect(
                !view.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")))
        }
        await view.pasteString("BB")?.value
        let replacement = FakeHexSource(count: Self.fileLength)
        switch change {
        case .selection: view.moveRight(nil); view.moveLeft(nil)
        case .column: view.insertTab(nil)
        case .mode: view.isInsertMode.toggle()
        case .content: source.data[0] = 0xFF
        case .source: view.dataSource = replacement
        case .focus: _ = view.resignFirstResponder()
        case .encoding: view.options.textEncoding = .latin1
        case .startup: break
        }
        gate.release()
        await job?.value
        #expect(spy.requests.isEmpty && spy.clipboardFailures.count == 2)
    }

    @Test func cutRefusesAChangedSourceAndFailedOrShortReads() async {
        let gate = ClipboardGate()
        source.copyStarted = { gate.start() }
        let job = view.cutSelection()
        await gate.waitUntilStarted()
        source.data[0] = 0xFF
        source.pendingCopy?()
        await job?.value
        #expect(source.data[0] == 0xFF && spy.requests.isEmpty)
        source.copyStarted = nil
        source.readError = ReadFailed()
        await view.cutSelection()?.value
        source.readError = nil
        source.copyShortBy = 1
        await view.cutSelection()?.value
        #expect(spy.requests.isEmpty && spy.clipboardFailures.count == 3)
    }

    @Test func textPasteAppendsToAnEmptyInsertView() async {
        source.data = Data()
        view.reloadData()
        view.isInsertMode = true
        view.insertTab(nil)
        view.options.textEncoding = .latin1
        await view.pasteString("é")?.value
        #expect(source.data == Data([0xE9]) && view.selection.cursor == 1)
    }
}

/// A uniquely named pasteboard for one test, so clipboard tests never replace the user's
/// clipboard; released when the test's suite instance goes away.
final class PrivatePasteboard {
    let pasteboard = NSPasteboard.withUniqueName()
    deinit { pasteboard.releaseGlobally() }
}

private final class ClipboardGate: Sendable {
    private let started = AsyncStream<Void>.makeStream()
    private let released = AsyncStream<Void>.makeStream()
    func start() { started.continuation.yield() }
    func pause() async { start(); await waitForSignal(released.stream) }
    func waitUntilStarted() async { await waitForSignal(started.stream) }
    func release() { released.continuation.yield() }
    private func waitForSignal(_ stream: AsyncStream<Void>) async {
        for await _ in stream { break }
    }
}
