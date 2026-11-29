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
        let operationCount = 96, saveInterval = 8, maximumEditLength = 16
        for step in 0..<operationCount {
            switch Int.random(in: 0..<4, using: &rng) {
            case 0 where !undo.isEmpty:
                redo.append(model)
                model = undo.removeLast()
                _ = session.undo()
            case 1 where !redo.isEmpty:
                undo.append(model)
                model = redo.removeLast()
                _ = session.redo()
            default:
                let offset = Int.random(in: 0...model.count, using: &rng)
                let removed = Int.random(
                    in: 0...min(maximumEditLength, model.count - offset), using: &rng)
                let count = Int.random(in: 1...maximumEditLength, using: &rng)
                let bytes = (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &rng) }
                let range = UInt64(offset)..<UInt64(offset + removed)
                try session.replace(
                    range, with: Data(bytes), selectionBefore: range,
                    selectionAfter: UInt64(offset)..<UInt64(offset))
                undo.append(model)
                redo.removeAll()
                model.replaceSubrange(offset..<(offset + removed), with: bytes)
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
