import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
struct LengthChangingSaveTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("LengthChangingSaveTests-\(UUID().uuidString)")
    var url: URL { folder.appendingPathComponent("file.bin") }
    let initial = Data((0..<256).map { UInt8($0) })

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try initial.write(to: url)
    }

    @Test(arguments: [false, true])
    func randomEditsRoundTripThroughRepeatedSaves(inPlace: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        if inPlace {
            try FileManager.default.linkItem(at: url, to: folder.appendingPathComponent("link.bin"))
        }
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        defer { session.close() }
        let seed: UInt64 = 0x8A11_5A7E
        var rng = SplitMix64(seed: seed)
        var model = Array(initial)
        var undo: [[UInt8]] = [], redo: [[UInt8]] = []
        func record(_ edited: [UInt8]) {
            undo.append(model)
            redo.removeAll()
            model = edited
        }
        func randomBytes(_ count: Int) -> [UInt8] {
            (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &rng) }
        }
        let operationCount = 96, saveInterval = 8, maximumEditLength = 16
        let maximumEditCount = 8, gapLength = 32
        // Overwrite and zero mix add and zero pieces with the shifted pieces that replace
        // leaves, so each save copies every piece kind from moved offsets.
        for step in 0..<operationCount {
            switch Int.random(in: 0..<7, using: &rng) {
            case 0 where !undo.isEmpty:
                redo.append(model)
                model = undo.removeLast()
                _ = session.undo()
            case 1 where !redo.isEmpty:
                undo.append(model)
                model = redo.removeLast()
                _ = session.redo()
            case 2 where !model.isEmpty:
                let offset = Int.random(in: 0..<model.count, using: &rng)
                let count = Int.random(
                    in: 1...min(maximumEditLength, model.count - offset), using: &rng)
                let bytes = randomBytes(count)
                let range = UInt64(offset)..<UInt64(offset + count)
                try session.overwrite(
                    Data(bytes), at: UInt64(offset), selectionBefore: range, selectionAfter: range)
                var edited = model
                edited.replaceSubrange(offset..<(offset + count), with: bytes)
                record(edited)
            case 3 where !model.isEmpty:
                let offset = Int.random(in: 0..<model.count, using: &rng)
                let count = Int.random(
                    in: 1...min(maximumEditLength, model.count - offset), using: &rng)
                let range = UInt64(offset)..<UInt64(offset + count)
                try session.zero(range, selectionBefore: range, selectionAfter: range)
                var edited = model
                edited.replaceSubrange(
                    offset..<(offset + count), with: repeatElement(0, count: count))
                record(edited)
            case 4:
                // Sorted replacements that may touch, as Replace All makes them (M9a D-l).
                var edited = model, edits: [RangeReplacement] = [], offset = 0
                for _ in 0..<Int.random(in: 1...maximumEditCount, using: &rng) {
                    let start = Int.random(
                        in: offset...min(model.count, offset + gapLength), using: &rng)
                    let removed = Int.random(
                        in: 0...min(maximumEditLength, model.count - start), using: &rng)
                    let bytes = randomBytes(Int.random(in: 0...maximumEditLength, using: &rng))
                    edits.append(
                        RangeReplacement(UInt64(start)..<UInt64(start + removed), with: Data(bytes))
                    )
                    offset = start + removed
                }
                for edit in edits.reversed() {
                    edited.replaceSubrange(
                        Int(edit.range.lowerBound)..<Int(edit.range.upperBound), with: edit.bytes)
                }
                try session.replace(edits, selectionBefore: 0..<0, selectionAfter: 0..<0)
                // The session records a step when any edit has a range or bytes.
                if edits.contains(where: { !$0.range.isEmpty || !$0.bytes.isEmpty }) {
                    record(edited)
                }
            default:
                let offset = Int.random(in: 0...model.count, using: &rng)
                let removed = Int.random(
                    in: 0...min(maximumEditLength, model.count - offset), using: &rng)
                let bytes = randomBytes(Int.random(in: 1...maximumEditLength, using: &rng))
                let range = UInt64(offset)..<UInt64(offset + removed)
                try session.replace(
                    range, with: Data(bytes), selectionBefore: range,
                    selectionAfter: UInt64(offset)..<UInt64(offset))
                var edited = model
                edited.replaceSubrange(offset..<(offset + removed), with: bytes)
                record(edited)
            }
            if (step + 1) % saveInterval == 0 {
                try await session.save()
                #expect(
                    try Data(contentsOf: url) == Data(model),
                    "seed \(seed), step \(step), in-place \(inPlace)")
            }
        }
    }

    @Test(arguments: [false, true])
    func undoAcrossALengthChangingSaveRestoresTheOriginalFile(inPlace: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        if inPlace {
            try FileManager.default.linkItem(at: url, to: folder.appendingPathComponent("link.bin"))
        }
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        defer { session.close() }
        try session.replace(
            0..<0, with: Data([0xAA]), selectionBefore: 0..<1, selectionAfter: 1..<1)
        try await session.save()
        _ = session.undo()
        try await session.save()
        #expect(try Data(contentsOf: url) == initial)
    }
}
