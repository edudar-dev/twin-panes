import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 400, height: 200)
private let shapingQueue = DispatchQueue(label: "virtual text view test copy")
/// Enough ten-byte rows for a selection past the 16 MiB limit.
private let rowCountOverCopyLimit: UInt64 = 2_000_000

private struct ReadFailure: Error, LocalizedError {
    var errorDescription: String? { "read failed" }
}

/// A view with a pasteboard of its own, which the test releases.
@MainActor
private func shown() async -> (VirtualTextView, InMemoryVirtualText) {
    let content = InMemoryVirtualText(rowCount: rowCountOverCopyLimit)
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.pasteboard = NSPasteboard.withUniqueName()
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return (view, content)
}

extension InMemoryVirtualText {
    fileprivate var copyRequests: [Range<UInt64>] {
        requests.compactMap { if case .copy(let bytes) = $0 { bytes } else { nil } }
    }
}

@Test @MainActor func copyPutsTheContentsTextForTheSelectionOnThePasteboard() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(10..<16)

    view.copy(nil)
    content.answerAll()

    #expect(content.copyRequests == [10..<16])
    #expect(view.pasteboard.string(forType: .string) == InMemoryVirtualText.copied(10..<16))
}

@Test @MainActor func copyOfACaretReadsNothing() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(4..<4)

    view.copy(nil)

    #expect(content.copyRequests.isEmpty)
}

@Test @MainActor func aSelectionAtTheLimitIsRead() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(0..<VirtualTextView.maxCopyBytes)

    view.copy(nil)

    #expect(content.copyRequests == [0..<VirtualTextView.maxCopyBytes])
}

@Test @MainActor func aConfiguredLimitAllowsLargerSelections() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    let larger = VirtualTextView.maxCopyBytes + 2
    view.copyLimit = larger
    view.select(0..<larger)
    let text = String(repeating: "a", count: Int(larger / 2))
    content.copiedText = text
    view.copy(nil)
    content.answerAll()
    #expect(content.copyRequests == [0..<larger])
    #expect(view.pasteboard.string(forType: .string) == text)
}

@Test @MainActor func aSelectionOverTheLimitIsRefusedAndNeverRead() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    var refusals: [VirtualTextCopyRefusal] = []
    view.onCopyRefusal = { refusals.append($0) }
    let overLimit = VirtualTextView.maxCopyBytes + 1
    view.select(0..<overLimit)

    view.copy(nil)

    #expect(
        refusals == [.tooLarge(selectedBytes: overLimit, limit: VirtualTextView.maxCopyBytes)])
    #expect(content.copyRequests.isEmpty)
}

@Test @MainActor func aFailedReadIsReportedAndLeavesThePasteboardAlone() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    var refusals: [VirtualTextCopyRefusal] = []
    view.onCopyRefusal = { refusals.append($0) }
    content.failure = ReadFailure()
    view.select(0..<5)

    view.copy(nil)
    content.answerAll()

    #expect(refusals == [.failed(message: "read failed")])
    #expect(view.pasteboard.string(forType: .string) == nil)
}

@Test @MainActor func aResultForAReplacedContentIsDropped() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(0..<5)
    view.copy(nil)

    view.content = InMemoryVirtualText(rowCount: 1)
    content.answerAll()

    #expect(view.pasteboard.string(forType: .string) == nil)
}

@Test @MainActor func anOlderCopyAnsweringLateDoesNotOverwriteANewerOne() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(0..<5)
    view.copy(nil)
    view.select(10..<16)
    view.copy(nil)

    content.answerNewest()
    content.answerAll()

    #expect(view.pasteboard.string(forType: .string) == InMemoryVirtualText.copied(10..<16))
}

@Test(arguments: [(UInt64(0), false), (5, true)])
@MainActor func copyIsEnabledInTheMenuOnlyWithASelection(length: UInt64, isEnabled: Bool) async {
    let (view, _) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(0..<length)
    let item = NSMenuItem(
        title: "Copy", action: #selector(VirtualTextView.copy(_:)), keyEquivalent: "c")

    #expect(view.validateMenuItem(item) == isEnabled)
}

@Test @MainActor func reflowDoesNotCancelACopyAlreadyInProgress() async {
    let (view, content) = await shown()
    defer { view.pasteboard.releaseGlobally() }
    view.select(10..<16)
    view.copy(nil)
    view.replaceContentPreservingPosition(InMemoryVirtualText(rowCount: rowCountOverCopyLimit))
    content.answerAll()
    #expect(view.pasteboard.string(forType: .string) == InMemoryVirtualText.copied(10..<16))
}
