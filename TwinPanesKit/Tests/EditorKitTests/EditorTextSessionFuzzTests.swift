import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import EditorKit
@testable import HexViewKit
@testable import TextEditKit

/// Random edits, undo, mode switches and saves on a real `EditorItem` in a window; after
/// each, the text view, the byte map and the line index are what decoding the session's
/// current bytes gives (docs/plans/M9a.md, D-e).
///
/// Not covered: edits AppKit delivers as several ranges (multiple selections), pasting or
/// dropping, and another encoding chosen after load (the detection stays the one the last
/// load made). Known gap of the fixes in docs/reviews/M9a-text-sync.md: a text window
/// over the cheap limit isn't decoded again around an edit next to invalid bytes.
@MainActor
@Suite(.serialized) struct EditorTextSessionFuzzTests {
    nonisolated static let seeds: [UInt64] = [1, 2, 3]
    nonisolated static let reloadWindowHeights = [100, 200, 400]
    private static let reloadSeed: UInt64 = 2
    private static let reloadOperationIndex = 20

    @Test(arguments: reloadWindowHeights)
    func reloadAfterCompositionAndUndoKeepsTextAndIndexesConsistent(windowHeight: Int) async throws
    {
        let run = FuzzRun(file: FuzzFile(kind: .utf8, isBigEndian: false), seed: Self.reloadSeed)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        try await run.start()
        run.setWindowHeight(CGFloat(windowHeight))
        for _ in 0...Self.reloadOperationIndex {
            try await run.perform(run.nextOperation())
            #expect(try run.firstMismatch() == nil)
        }
    }

    @Test(arguments: FuzzFile.all, seeds)
    func theTextAndItsIndexesMatchTheSessionAfterEveryOperation(
        file: FuzzFile, seed: UInt64
    ) async throws {
        try await Self.runFuzz(file: file, seed: seed)
    }

    @Test(arguments: FuzzRegression.all)
    func seedsThatOnceFailedStayFixed(regression: FuzzRegression) async throws {
        try await Self.runFuzz(file: regression.file, seed: regression.seed)
    }

    private static func runFuzz(file: FuzzFile, seed: UInt64) async throws {
        let run = FuzzRun(file: file, seed: seed)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        traceFuzzStep("\(file.testDescription), seed \(seed): opening")
        try await run.start()
        var performed: [String] = []
        for index in 0..<file.operationCount {
            let operation = run.nextOperation()
            performed.append("\(operation)")
            let context = "\(file.testDescription), seed \(seed), operation \(index)"
            traceFuzzStep("\(context): \(operation)")
            do {
                try await run.perform(operation)
                if let mismatch = try run.firstMismatch() {
                    Issue.record("\(context): \(mismatch)\n\(performed.joined(separator: "\n"))")
                    return
                }
            } catch {
                Issue.record("\(context): \(error)\n\(performed.joined(separator: "\n"))")
                return
            }
            traceFuzzStep("\(context): done")
        }
    }
}

@MainActor
private final class FuzzRun {
    private static let noReplacement = NSRange(location: NSNotFound, length: 0)
    private static let typedTexts = [
        "a", "xy", "\u{E9}", "\u{4F60}", "\u{1F600}", "\r", "\n", "\r\n", "",
    ]
    private static let markedTexts = ["n", "ni", "k"]
    private static let committedTexts = ["\u{4F60}", "\u{E9}", "k"]
    private static let hexDigits = ["00", "A5", "FF", "3C", "80"]
    private static let typedLetters = ["a", "Z", "\n", " "]
    private static let replacementBytes: [UInt8] = [0x61, 0x0A, 0x0D, 0xFF, 0xC3, 0x80, 0xE9, 0x00]
    private static let maxSelectionLength = 3
    private static let maxReplacementLength: UInt64 = 5
    private static let sampledQueryCount = 60

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorTextSessionFuzzTests-\(UUID().uuidString)")
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)
    private var rng: SplitMix64
    private let file: FuzzFile
    private var item: EditorItem!
    private var url: URL { folder.appendingPathComponent("fuzz.txt") }

    init(file: FuzzFile, seed: UInt64) {
        rng = SplitMix64(state: seed)
        self.file = file
    }

    func start() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try file.bytes(using: &rng).write(to: url)
        let opened = try EditorItem(url: url)
        window.contentViewController = opened.viewController
        item = opened
        item.isInsertMode = Bool.random(using: &rng)
        item.setMode(.text)
        await item.finishTextLoad()
    }

    func setWindowHeight(_ height: CGFloat) {
        window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: height))
        window.layoutIfNeeded()
    }

    // MARK: Choosing

    func nextOperation() -> FuzzOperation {
        let roll = Int.random(in: 0..<100, using: &rng)
        switch roll {
        case 0..<8: return .undo
        case 8..<13: return .redo
        case 13..<19: return .switchMode
        case 19..<22: return .save
        case 22..<24: return .revert
        case 24..<26: return .reloadFile(file.bytes(using: &rng))
        case 26..<31: return sessionReplace()
        default: return item.mode == .text ? textOperation() : hexOperation()
        }
    }

    func textOperation() -> FuzzOperation {
        let characters = item.textView!.string as NSString
        let selection = selection(in: characters)
        switch Int.random(in: 0..<100, using: &rng) {
        case 0..<50: return .type(Self.typedTexts.randomElement(using: &rng)!, selection)
        case 50..<65: return .deleteBackward(selection)
        case 65..<75: return .deleteForward(selection)
        case 75..<85: return .returnKey(selection)
        case 85..<93:
            return .commitComposition(
                marked: Self.markedTexts.randomElement(using: &rng)!,
                committed: Self.committedTexts.randomElement(using: &rng)!, at: selection.location)
        default:
            return .cancelComposition(
                marked: Self.markedTexts.randomElement(using: &rng)!, at: selection.location)
        }
    }

    func hexOperation() -> FuzzOperation {
        let selection = byteSelection()
        switch Int.random(in: 0..<100, using: &rng) {
        case 0..<55:
            let isHexColumn = Bool.random(using: &rng)
            let typed =
                isHexColumn
                ? Self.hexDigits.randomElement(using: &rng)!
                : Self.typedLetters.randomElement(using: &rng)!
            return .hexType(typed, column: isHexColumn ? .hex : .text, selecting: selection)
        case 55..<75: return .hexDeleteBackward(selection)
        case 75..<95: return .hexDeleteForward(selection)
        default: return .toggleInsertMode
        }
    }

    func sessionReplace() -> FuzzOperation {
        let range = byteSelection(maxLength: Self.maxReplacementLength)
        let count = Int.random(in: 0...Int(Self.maxReplacementLength), using: &rng)
        let bytes = (0..<count).map { _ in Self.replacementBytes.randomElement(using: &rng)! }
        return .sessionReplace(range, Data(bytes))
    }

    func byteSelection(maxLength: UInt64 = 3) -> Range<UInt64> {
        let start = UInt64.random(in: 0...item.length, using: &rng)
        let end = min(item.length, start + UInt64.random(in: 0...maxLength, using: &rng))
        return start..<end
    }

    /// Between characters: a caret never splits a surrogate pair.
    func selection(in characters: NSString) -> NSRange {
        func boundary(_ unit: Int) -> Int {
            let isInsidePair =
                unit > 0 && unit < characters.length
                && UTF16.isTrailSurrogate(characters.character(at: unit))
                && UTF16.isLeadSurrogate(characters.character(at: unit - 1))
            return isInsidePair ? unit - 1 : unit
        }
        let start = boundary(Int.random(in: 0...characters.length, using: &rng))
        let length = Int.random(in: 0...Self.maxSelectionLength, using: &rng)
        let end = boundary(min(characters.length, start + length))
        return NSRange(location: start, length: end - start)
    }

    // MARK: Performing

    func perform(_ operation: FuzzOperation) async throws {
        switch operation {
        case .type(let text, let selection):
            item.textView!.setSelectedRange(selection)
            item.textView!.insertText(text, replacementRange: Self.noReplacement)
        case .deleteBackward(let selection):
            item.textView!.setSelectedRange(selection)
            item.textView!.deleteBackward(nil)
        case .deleteForward(let selection):
            item.textView!.setSelectedRange(selection)
            item.textView!.deleteForward(nil)
        case .returnKey(let selection):
            item.textView!.setSelectedRange(selection)
            item.textView!.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .commitComposition(let marked, let committed, let location):
            compose(marked, at: location)
            item.textView!.insertText(committed, replacementRange: Self.noReplacement)
        case .cancelComposition(let marked, let location):
            compose(marked, at: location)
            item.textView!.setMarkedText(
                "", selectedRange: NSRange(location: 0, length: 0),
                replacementRange: Self.noReplacement)
            item.textView!.unmarkText()
        case .hexType(let text, let column, let selection):
            item.hexView.activeColumn = column
            item.hexView.select(selection)
            item.hexView.insertText(text)
        case .hexDeleteBackward(let selection):
            item.hexView.select(selection)
            item.hexView.deleteBackward(nil)
        case .hexDeleteForward(let selection):
            item.hexView.select(selection)
            item.hexView.deleteForward(nil)
        case .toggleInsertMode: item.isInsertMode.toggle()
        case .sessionReplace(let range, let bytes):
            let end = range.lowerBound + UInt64(bytes.count)
            try item.session.replace(
                range, with: bytes, selectionBefore: range, selectionAfter: end..<end)
        case .undo: performHistoryStep(item.canUndo, inText: item.undoInText, inHex: item.undo)
        case .redo: performHistoryStep(item.canRedo, inText: item.redoInText, inHex: item.redo)
        case .switchMode: item.setMode(item.mode == .text ? .hex : .text)
        case .save:
            try await item.save()
            await item.finishSaving()
            let onDisk = try Data(contentsOf: url)
            if onDisk != (try item.read(0..<item.length)) { throw FuzzError.savedFileDiffers }
        case .revert: item.session.revert()
        case .reloadFile(let bytes):
            try bytes.write(to: url)
            try item.session.reloadDiscardingEdits()
        }
        await item.finishTextLoad()
    }

    private func compose(_ marked: String, at location: Int) {
        item.textView!.setSelectedRange(NSRange(location: location, length: 0))
        item.textView!.setMarkedText(
            marked, selectedRange: NSRange(location: (marked as NSString).length, length: 0),
            replacementRange: Self.noReplacement)
    }

    func performHistoryStep(
        _ isAvailable: Bool, inText: () -> Void, inHex: () -> UndoStack.State?
    ) {
        guard isAvailable else { return }
        if item.mode == .text { inText() } else { _ = inHex() }
    }

    private enum FuzzError: Error { case savedFileDiffers }

    // MARK: Checking

    /// What differs from decoding the session's bytes afresh, or nil. The text view is
    /// stale while the tab shows Hex, so nothing is checked then.
    func firstMismatch() throws -> String? {
        guard item.mode == .text else { return nil }
        guard let text = item.controller.textController, case .loaded(let loaded) = text.loadState
        else { return "the text isn't loaded" }
        let bytes = try item.read(UInt64(loaded.detection.byteOrderMarkLength)..<item.length)
        let fresh = TextDecoder.decode(bytes, as: loaded.detection.encoding)
        let storage = text.textView.textStorage!
        // Compared as UTF-16: String equality ignores canonical equivalence.
        guard Array(storage.string.utf16) == Array(fresh.text.utf16) else {
            return firstDifference(Array(storage.string.utf16), Array(fresh.text.utf16))
        }
        let tinted = placeholderOffsets(in: storage)
        guard tinted == fresh.placeholders.map(\.unitOffset) else {
            return "placeholders at \(tinted), expected \(fresh.placeholders.map(\.unitOffset))"
        }
        guard loaded.lineStarts == LineStarts(fresh.text) else { return "line starts differ" }
        return mapMismatch(loaded.byteMap, fresh: fresh, encoding: loaded.detection.encoding)
    }

    private static let contextUnitCount = 12

    private func firstDifference(_ shown: [UInt16], _ expected: [UInt16]) -> String {
        let index =
            zip(shown, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            ?? min(shown.count, expected.count)
        func around(_ units: [UInt16]) -> String {
            let window =
                max(
                    0, index - Self.contextUnitCount)..<min(
                    units.count, index + Self.contextUnitCount)
            return String(decoding: units[window], as: UTF16.self).debugDescription
        }
        return
            "text differs from unit \(index) (\(shown.count) units, expected \(expected.count)): "
            + "shown \(around(shown)), expected \(around(expected))"
    }

    private func placeholderOffsets(in storage: NSTextStorage) -> [Int] {
        var offsets: [Int] = []
        storage.enumerateAttribute(
            .backgroundColor, in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            if value != nil { offsets += Array(range.location..<NSMaxRange(range)) }
        }
        return offsets
    }

    func mapMismatch(
        _ map: TextByteMap, fresh: DecodedText, encoding: TextEncoding
    ) -> String? {
        let freshMap = TextByteMap(fresh, encoding: encoding)
        guard map.unitCount == freshMap.unitCount, map.byteCount == freshMap.byteCount else {
            return "map spans \(map.unitCount) units, \(map.byteCount) bytes; expected "
                + "\(freshMap.unitCount), \(freshMap.byteCount)"
        }
        let characters = fresh.text as NSString
        for unit in queried(upTo: map.unitCount)
        where map.byteOffset(forUnit: unit, in: characters)
            != freshMap.byteOffset(forUnit: unit, in: characters)
        {
            return "unit \(unit) is at byte \(map.byteOffset(forUnit: unit, in: characters)), "
                + "expected \(freshMap.byteOffset(forUnit: unit, in: characters))"
        }
        for byte in queried(upTo: map.byteCount)
        where map.unitOffset(forByte: byte, in: characters)
            != freshMap.unitOffset(forByte: byte, in: characters)
        {
            return "byte \(byte) is at unit \(map.unitOffset(forByte: byte, in: characters)), "
                + "expected \(freshMap.unitOffset(forByte: byte, in: characters))"
        }
        return nil
    }

    /// Every offset of a short text, else a sample.
    func queried(upTo count: Int) -> [Int] {
        guard count > Self.sampledQueryCount else { return Array(0...count) }
        return [0, count]
            + (0..<Self.sampledQueryCount).map { _ in Int.random(in: 0...count, using: &rng) }
    }
}
