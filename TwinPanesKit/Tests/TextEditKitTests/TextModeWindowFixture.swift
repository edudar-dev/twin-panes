import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

let windowLines = "alpha\nbravo\ncharlie\ndelta\n"
let windowAccented = "caf\u{E9}\nna\u{EF}ve\n\u{65E5}\u{672C}\n"

func utf8(_ text: String) -> [UInt8] { Array(text.utf8) }

func utf16(_ text: String, bigEndian: Bool) -> [UInt8] {
    let marker: UInt16 = 0xFEFF
    return ([marker] + Array(text.utf16)).flatMap { unit in
        let (high, low) = (UInt8(unit >> 8), UInt8(unit & 0xFF))
        return bigEndian ? [high, low] : [low, high]
    }
}

/// A file in an edit buffer, shown by a controller in a window.
@MainActor
final class WindowFixture {
    static let windowSize = NSSize(width: 400, height: 300)

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("TextModeWindowTests-\(UUID().uuidString)")
    let buffer: EditBuffer
    let controller = TextModeViewController()
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: windowSize),
        styleMask: [.titled], backing: .buffered, defer: false)
    private(set) var shown: EditSnapshot
    var textView: NSTextView { controller.textView }
    var storageText: String { textView.textStorage?.string ?? "" }

    init(_ bytes: [UInt8]) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("file.bin")
        try Data(bytes).write(to: url)
        buffer = try EditBuffer(original: try ByteSource(url: url), addDirectory: folder)
        shown = buffer.snapshot()
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(Self.windowSize)
        await controller.load(shown)
        window.layoutIfNeeded()
        window.displayIfNeeded()
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    var loaded: LoadedText? {
        if case .loaded(let loaded) = controller.loadState { return loaded }
        return nil
    }

    func edit(_ range: Range<UInt64>, with bytes: [UInt8]) throws {
        try buffer.replace(range, with: Data(bytes))
    }

    /// The window `TextTreeDiff` finds between what the view shows and the buffer now.
    func change() throws -> TextWindow? {
        let loaded = try #require(loaded)
        let diff = TextTreeDiff(
            encoding: loaded.detection.encoding,
            byteOrderMarkLength: loaded.detection.byteOrderMarkLength)
        guard case .window(let window) = try diff.change(from: shown, to: buffer.snapshot())
        else { return nil }
        return window
    }

    /// Applies the buffer's current version; `shown` moves on when the view took it.
    func applyCurrent() async throws -> Bool {
        let window = try #require(try change())
        let snapshot = buffer.snapshot()
        let applied = await controller.apply(window, from: snapshot)
        if applied { shown = snapshot }
        return applied
    }

    /// What a full decode of the buffer's current version gives, in the loaded encoding.
    func freshDecode() throws -> DecodedText {
        let loaded = try #require(loaded)
        let skip = UInt64(loaded.detection.byteOrderMarkLength)
        let snapshot = buffer.snapshot()
        return TextDecoder.decode(
            try snapshot.read(skip..<snapshot.length), as: loaded.detection.encoding)
    }

    func expectViewShowsCurrentVersion() throws {
        let fresh = try freshDecode()
        let loaded = try #require(loaded)
        #expect(storageText == fresh.text)
        #expect(loaded.lineStarts == LineStarts(fresh.text))
        #expect(controller.lineNumberRuler?.lineStarts == loaded.lineStarts)
        let freshMap = TextByteMap(fresh, encoding: loaded.detection.encoding)
        let characters = fresh.text as NSString
        // Queries on a map of another length would trap.
        guard loaded.byteMap.unitCount == freshMap.unitCount,
            loaded.byteMap.byteCount == freshMap.byteCount
        else {
            Issue.record("the map's length differs from a fresh map's")
            return
        }
        for unit in 0...characters.length {
            #expect(
                loaded.byteMap.byteOffset(forUnit: unit, in: characters)
                    == freshMap.byteOffset(forUnit: unit, in: characters), "unit \(unit)")
        }
        for byte in 0...freshMap.byteCount {
            #expect(
                loaded.byteMap.unitOffset(forByte: byte, in: characters)
                    == freshMap.unitOffset(forByte: byte, in: characters), "byte \(byte)")
        }
        let tinted = (0..<characters.length).filter {
            textView.textStorage?.attribute(.backgroundColor, at: $0, effectiveRange: nil) != nil
        }
        #expect(tinted == fresh.placeholders.map(\.unitOffset))
    }
}
