import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit
@testable import HexViewKit

/// A file the round trip starts from, optionally read as an encoding detection never picks.
struct RoundTripCase: CustomTestStringConvertible, Sendable {
    let file: FuzzFile
    var readAs: TextEncoding?
    var testDescription: String {
        file.testDescription + (readAs.map { " read as \($0)" } ?? "")
    }

    static let all: [RoundTripCase] =
        FuzzFile.all.map { RoundTripCase(file: $0) }
        + [TextEncoding.isoLatin1, .macRoman].map {
            RoundTripCase(file: FuzzFile(kind: .cp1252, isBigEndian: false), readAs: $0)
        }
}

/// Random text and hex edits, mode switches, undo, redo, conversions, Replace All and saves
/// on a real file (D70, D71, docs/spec/editors.md#editable-text-mode). After each step the session's bytes are the
/// byte-level model's and the text view shows their decoding; after each save so is the
/// file on disk. Every edit is its own undo step here: typing bursts are broken between
/// steps, so the history doesn't depend on timing.
@MainActor
@Suite(.serialized) struct EditorRoundTripFuzzTests {
    /// One seed under Thread Sanitizer, where each session is many times slower: it looks
    /// for races, and the other seeds mostly repeat the same threads' work. CI asks for all
    /// of them on `main`.
    nonisolated static let seeds: [UInt64] =
        isThreadSanitized && ProcessInfo.processInfo.environment["ALL_FUZZ_SEEDS"] != "1"
        ? [1] : [1, 2, 3, 4]
    /// The sanitizer's runtime is loaded only into builds made with it.
    private nonisolated static var isThreadSanitized: Bool {
        let anyLoadedImage = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(anyLoadedImage, "__tsan_init") != nil
    }
    nonisolated static let operationCount = 80

    @Test(arguments: RoundTripCase.all, seeds)
    func theFileMatchesTheModelThroughModesAndSaves(
        start: RoundTripCase, seed: UInt64
    ) async throws {
        let run = RoundTrip(start: start, seed: seed)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        try await run.open()
        for index in 0..<Self.operationCount {
            try await run.step()
            if let mismatch = try run.firstMismatch() {
                let steps = run.log.joined(separator: "\n")
                Issue.record(
                    "\(start.testDescription), seed \(seed), operation \(index): \(mismatch)\n\(steps)"
                )
                return
            }
        }
        try await run.saveAndCompare()
    }
}

@MainActor
private final class RoundTrip {
    private static let noReplacement = NSRange(location: NSNotFound, length: 0)
    private static let typedTexts = [
        "a", "xy", "\u{E9}", "\u{4F60}", "\u{1F600}", "\r", "\n", "\r\n", "",
    ]
    private static let composedTexts = ["\u{4F60}", "\u{E9}", "k"]
    private static let patterns = ["a", "b", "x"]
    private static let patternReplacements = ["", "q", "qq", "\u{E9}", "\u{4F60}"]
    private static let hexBytes: [UInt8] = [0x00, 0x0A, 0x0D, 0x61, 0x80, 0xA5, 0xC3, 0xE9, 0xFF]
    private static let maxSelectionLength = 3

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorRoundTripFuzzTests-\(UUID().uuidString)")
    /// Each entry is added before its operation is performed.
    private(set) var log: [String] = []
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: true)
    private let start: RoundTripCase
    private var rng: SplitMix64
    private var item: EditorItem!
    private var model = FileModel(FileVersion(Data()))
    private var url: URL { folder.appendingPathComponent("round-trip.txt") }

    init(start: RoundTripCase, seed: UInt64) {
        self.start = start
        rng = SplitMix64(state: seed)
    }

    func open() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = start.file.bytes(using: &rng)
        try bytes.write(to: url)
        item = try EditorItem(url: url)
        window.contentViewController = item.viewController
        item.isInsertMode = Bool.random(using: &rng)
        item.setMode(.text)
        await item.finishTextLoad()
        if let encoding = start.readAs {
            item.readText(as: encoding)
            await item.finishTextLoad()
        }
        model = FileModel(FileVersion(bytes, recorded: try loadedText().detection))
    }

    private struct Failure: Error { let reason: String }

    private func loadedText() throws -> LoadedText {
        guard case .loaded(let loaded) = item.controller.textController?.loadState else {
            throw Failure(reason: "the text isn't loaded")
        }
        return loaded
    }

    func firstMismatch() throws -> String? {
        let bytes = try item.read(0..<item.length)
        let expected = model.current.bytes
        if bytes != expected { return "bytes \(Array(bytes)), expected \(Array(expected))" }
        if item.canUndo != model.canUndo || item.canRedo != model.canRedo {
            return "undo \(item.canUndo), redo \(item.canRedo) disagree with the model"
        }
        guard item.mode == .text else { return nil }
        let detection = try loadedText().detection
        if let recorded = model.current.recorded, recorded != detection {
            return "read as \(detection), recorded \(recorded)"
        }
        let body = Data(bytes.dropFirst(detection.byteOrderMarkLength))
        let fresh = TextDecoder.decode(body, as: detection.encoding).text
        let shown = item.textView!.string
        return Array(shown.utf16) == Array(fresh.utf16)
            ? nil : "shown \(shown.debugDescription), expected \(fresh.debugDescription)"
    }

    func saveAndCompare() async throws {
        try await item.save()
        await item.finishSaving()
        model.save()
        let onDisk = try Data(contentsOf: url)
        #expect(onDisk == model.current.bytes, "\(start.testDescription): saved file differs")
    }

    func step() async throws {
        item.breakTypingBurst()
        switch Int.random(in: 0..<100, using: &rng) {
        case 0..<10: undo()
        case 10..<17: redo()
        case 17..<25: switchMode()
        case 25..<33:
            log.append("save")
            try await saveAndCompare()
        case 33..<35:
            log.append("revert")
            item.session.revert()
            model.revert()
        case 35..<40: try sessionReplace()
        default:
            if item.mode == .hex { try hexEdit() } else { try await textStep() }
        }
        await item.finishTextLoad()
    }

    private func undo() {
        log.append("undo")
        guard model.canUndo else { return }
        if item.mode == .text { item.undoInText() } else { _ = item.undo() }
        model.undo()
    }

    private func redo() {
        log.append("redo")
        guard model.canRedo else { return }
        if item.mode == .text { item.redoInText() } else { _ = item.redo() }
        model.redo()
    }

    private func switchMode() {
        log.append("switch mode")
        item.setMode(item.mode == .text ? .hex : .text)
    }

    private func randomBytes() -> Data {
        let count = Int.random(in: 0...Self.maxSelectionLength, using: &rng)
        return Data((0..<count).map { _ in Self.hexBytes.randomElement(using: &rng)! })
    }

    private func byteRange() -> Range<Int> {
        let length = Int(item.length)
        let start = Int.random(in: 0...length, using: &rng)
        return start..<min(length, start + Int.random(in: 0...Self.maxSelectionLength, using: &rng))
    }

    private func record(_ bytes: Data) { model.edit(to: FileVersion(bytes)) }

    private func splicing(_ range: Range<Int>, with bytes: Data) -> Data {
        var result = model.current.bytes
        result.replaceSubrange(range, with: bytes)
        return result
    }

    private func sessionReplace() throws {
        let range = byteRange()
        let bytes = randomBytes()
        log.append("session replace \(range) with \(Array(bytes))")
        guard !range.isEmpty || !bytes.isEmpty else { return }
        let fileRange = UInt64(range.lowerBound)..<UInt64(range.upperBound)
        try item.session.replace(
            fileRange, with: bytes, selectionBefore: fileRange, selectionAfter: 0..<0)
        record(splicing(range, with: bytes))
    }

    /// A byte typed as two hex digits at a caret, or a selection deleted (zeroed in
    /// overwrite mode, where `deleteBackward` would take a one-byte selection for a caret).
    private func hexEdit() throws {
        let range = byteRange()
        if range.isEmpty {
            let offset = range.lowerBound
            guard item.isInsertMode || offset < Int(item.length) else { return }
            let byte = Self.hexBytes.randomElement(using: &rng)!
            log.append("type byte \(byte) at \(offset), insert \(item.isInsertMode)")
            item.hexView.activeColumn = .hex
            item.hexView.select(UInt64(offset)..<UInt64(offset))
            item.hexView.insertText(String(format: "%02X", byte))
            record(splicing(offset..<(offset + (item.isInsertMode ? 0 : 1)), with: Data([byte])))
        } else {
            log.append("delete bytes \(range), insert \(item.isInsertMode)")
            item.hexView.select(UInt64(range.lowerBound)..<UInt64(range.upperBound))
            item.hexView.delete(nil)
            record(splicing(range, with: Data(count: item.isInsertMode ? 0 : range.count)))
        }
    }

    private func textStep() async throws {
        switch Int.random(in: 0..<100, using: &rng) {
        case 0..<8: try convertToUTF8()
        case 8..<18: try convertLineEndings()
        case 18..<28: try await replaceAll()
        case 28..<38: try compose()
        default: try type()
        }
    }

    private func currentText() throws -> FileText {
        FileText(model.current.bytes, try loadedText().detection)
    }

    /// Selects between characters and returns what the view then selects.
    private func select() -> NSRange {
        let characters = item.textView!.string as NSString
        func boundary(_ unit: Int) -> Int {
            guard unit < characters.length else { return characters.length }
            let isTrail = UTF16.isTrailSurrogate(characters.character(at: unit))
            return isTrail && unit > 0 ? unit - 1 : unit
        }
        let start = boundary(Int.random(in: 0...characters.length, using: &rng))
        let end = boundary(start + Int.random(in: 0...Self.maxSelectionLength, using: &rng))
        item.textView!.setSelectedRange(NSRange(location: start, length: max(0, end - start)))
        return item.textView!.selectedRange()
    }

    /// Records what typing `typed` over `units` does: nothing if the encoding can't hold
    /// it, and the file's line ending too if it leaves the end without one (D-g).
    private func recordTyping(_ typed: String, over units: NSRange, in text: FileText) {
        guard var bytes = try? TextEncoder.encode(typed, as: text.encoding) else { return }
        if NSMaxRange(units) == text.unitCount, let last = typed.unicodeScalars.last,
            last != "\n", last != "\r"
        {
            bytes += encodedEnding(text.lineEndings.dominant, in: text.encoding)
        }
        let range =
            text.byteOffset(ofUnit: units.location)..<text.byteOffset(ofUnit: NSMaxRange(units))
        record(splicing(range, with: bytes))
    }

    private func characters(of ending: LineEnding) -> String {
        switch ending {
        case .lf: "\n"
        case .crlf: "\r\n"
        case .cr: "\r"
        }
    }

    private func encodedEnding(_ ending: LineEnding, in encoding: TextEncoding) -> Data {
        // Every supported encoding holds the ASCII line endings.
        try! TextEncoder.encode(characters(of: ending), as: encoding)
    }

    private func type() throws {
        let text = try currentText()
        let selection = select()
        var typed = Self.typedTexts.randomElement(using: &rng)!
        if typed.isEmpty, selection.length == 0 { typed = "a" }
        if typed == "\n", Bool.random(using: &rng) {
            log.append("return over \(selection)")
            item.textView!.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            typed = characters(of: text.lineEndings.dominant)
        } else {
            // Deleting types nothing: deleteBackward would widen a selection of half a CR LF.
            log.append("type \(typed.debugDescription) over \(selection)")
            item.textView!.insertText(typed, replacementRange: Self.noReplacement)
        }
        recordTyping(typed, over: selection, in: text)
    }

    /// An input method's composition at a caret, committed or cancelled.
    private func compose() throws {
        let text = try currentText()
        let caret = NSRange(location: select().location, length: 0)
        item.textView!.setSelectedRange(caret)
        item.textView!.setMarkedText(
            "ni", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: Self.noReplacement)
        if Bool.random(using: &rng) {
            let committed = Self.composedTexts.randomElement(using: &rng)!
            log.append("commit \(committed.debugDescription) at \(caret.location)")
            item.textView!.insertText(committed, replacementRange: Self.noReplacement)
            recordTyping(committed, over: caret, in: text)
        } else {
            log.append("cancel composition at \(caret.location)")
            item.textView!.setMarkedText(
                "", selectedRange: NSRange(location: 0, length: 0),
                replacementRange: Self.noReplacement)
            item.textView!.unmarkText()
        }
    }

    private func convertToUTF8() throws {
        log.append("convert to UTF-8")
        let detection = try loadedText().detection
        let text = try currentText()
        let isUTF16 =
            detection.encoding == .utf16LittleEndian || detection.encoding == .utf16BigEndian
        let expected: UTF8ConversionOffer =
            detection.encoding == .utf8
            ? .unavailable
            : isUTF16 && text.hasPlaceholders
                ? .refused(EditorItem.utf16PlaceholderRefusal) : .offered(detection.encoding)
        let offer = item.utf8ConversionOffer
        guard offer == expected else { throw Failure(reason: "offered \(offer), not \(expected)") }
        guard case .offered = offer else { return }
        item.convertToUTF8()
        // An empty file has nothing to rewrite, so no undo step.
        guard !model.current.bytes.isEmpty else { return }
        model.current.recorded = detection
        let converted = text.asUTF8
        let utf8 = EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        model.edit(to: FileVersion(converted, recorded: converted.isEmpty ? nil : utf8))
    }

    private func convertLineEndings() throws {
        let target = LineEnding.allCases.randomElement(using: &rng)!
        log.append("line endings to \(target)")
        let text = try currentText()
        let counts = text.lineEndings
        let isEnabled =
            counts.lf + counts.crlf + counts.cr > 0 && (counts.isMixed || counts.dominant != target)
        guard item.canConvertLineEndings(to: target) == isEnabled else {
            throw Failure(reason: "line endings \(counts) to \(target): enabled \(!isEnabled)")
        }
        guard isEnabled else { return }
        item.convertLineEndings(to: target)
        record(text.withLineEndings(encodedEnding(target, in: text.encoding)))
    }

    private func replaceAll() async throws {
        let pattern = Self.patterns.randomElement(using: &rng)!
        let replacement = Self.patternReplacements.randomElement(using: &rng)!
        log.append("replace all \(pattern) with \(replacement.debugDescription)")
        let text = try currentText()
        let controller = item.controller
        controller.findBar.field.stringValue = pattern
        controller.findBar.replaceField.stringValue = replacement
        controller.findBar.textOptions = .init()
        controller.editorReplaceAll(nil)
        while controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
        }
        controller.onSearchFinished = nil
        let isMatch = { (character: FileCharacter) in
            character.scalar == pattern.unicodeScalars.first
        }
        guard text.characters.contains(where: isMatch),
            let bytes = try? TextEncoder.encode(replacement, as: text.encoding)
        else { return }
        record(text.rewritten { isMatch($0) ? bytes : nil })
    }
}
