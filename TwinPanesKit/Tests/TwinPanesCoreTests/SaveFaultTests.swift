import Foundation
import Testing

@testable import TwinPanesCore

/// The fault-injection gate for saving (D17, D35, docs/spec/storage.md#saving-strategies-and-concurrency): a kill or a power loss at every
/// operation of strategies A and B leaves the file with either its old or its new
/// contents, after recovery's rollback.
struct SaveFaultTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SaveFaultTests-\(UUID().uuidString)")
    let original = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Where the mid-file cases insert or delete, so the whole tail after it moves.
    static let middle: UInt64 = 35_000
    static let changedLength = 20_000

    /// How a save changes the file's length, on top of two same-length overwrites.
    enum Resize {
        case none
        case appendTail(Int)
        case cutTail(Int)
        case insertMiddle(Int)
        case deleteMiddle(Int)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// A fresh copy of the file (hard-linked for strategy B), its edited version and plan.
    func prepare(inPlace: Bool, resize: Resize) throws -> (URL, EditSnapshot, SavePlan, Data) {
        let url = folder.appendingPathComponent("file.bin")
        let link = folder.appendingPathComponent("link.bin")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: link)
        try original.write(to: url)
        if inPlace { try FileManager.default.linkItem(at: url, to: link) }
        let buffer = EditBuffer(original: try ByteSource(url: url))
        let opened = buffer.tree
        try buffer.overwrite(at: 5, with: Data([0xAA, 0xBB]))
        try buffer.overwrite(at: 69_990, with: Data(repeating: 0xCC, count: 10))
        switch resize {
        case .none:
            break
        case .appendTail(let count):
            try buffer.replace(
                buffer.length..<buffer.length, with: Data(repeating: 0xAB, count: count))
        case .cutTail(let count):
            try buffer.replace((buffer.length - UInt64(count))..<buffer.length, with: Data())
        case .insertMiddle(let count):
            try buffer.replace(
                Self.middle..<Self.middle, with: Data(repeating: 0xAB, count: count))
        case .deleteMiddle(let count):
            try buffer.replace(Self.middle..<(Self.middle + UInt64(count)), with: Data())
        }
        let snapshot = buffer.snapshot()
        let plan = SavePlan(saved: opened, current: buffer.tree, diskMatchesSaved: true)
        return (url, snapshot, plan, try snapshot.read(0..<snapshot.length))
    }

    @Test(arguments: [false, true], [false, true])
    func everyCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(inPlace: inPlace, powerLoss: powerLoss, resize: .none)
    }

    @Test(arguments: [false, true], [false, true])
    func everyGrowingCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(
            inPlace: inPlace, powerLoss: powerLoss, resize: .appendTail(Self.changedLength))
    }

    @Test(arguments: [false, true], [false, true])
    func everyShrinkingCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(
            inPlace: inPlace, powerLoss: powerLoss, resize: .cutTail(Self.changedLength))
    }

    @Test(arguments: [false, true], [false, true])
    func everyMidFileInsertCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(
            inPlace: inPlace, powerLoss: powerLoss, resize: .insertMiddle(Self.changedLength))
    }

    @Test(arguments: [false, true], [false, true])
    func everyMidFileDeleteCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(
            inPlace: inPlace, powerLoss: powerLoss, resize: .deleteMiddle(Self.changedLength))
    }

    /// The mid-file cases only test the shifted-tail path if the save rewrites every byte
    /// from the edit to the end of the file, which the journal then has to keep.
    @Test(arguments: [Resize.insertMiddle(changedLength), .deleteMiddle(changedLength)])
    func midFileResizeRewritesTheWholeTail(resize: Resize) throws {
        defer { cleanUp() }
        let (_, snapshot, plan, _) = try prepare(inPlace: true, resize: resize)
        let tail = try #require(plan.ranges.last)
        #expect(tail.lowerBound <= Self.middle && tail.upperBound == snapshot.length)
    }

    func checkCrashes(inPlace: Bool, powerLoss: Bool, resize: Resize) throws {
        let journal = folder.appendingPathComponent(SaveJournal.fileName)
        var crashes = 0
        let maximumOperations = 80
        var completed = false
        for n in 1...maximumOperations {
            let (url, snapshot, plan, edited) = try prepare(
                inPlace: inPlace, resize: resize)
            let fs = CrashingFileSystem(crashAt: n)
            let saved = try? Saver(fileSystem: fs).save(
                snapshot, plan: plan, to: url, inPlaceJournal: inPlace ? journal : nil)
            guard fs.crashed else {
                #expect(try saved != nil && Data(contentsOf: url) == edited)
                completed = true
                break
            }
            crashes += 1
            if powerLoss { fs.powerLoss() }
            try SaveJournal.rollBackIfNeeded(journal, fileSystem: RealFileSystem())  // relaunch
            let disk = try Data(contentsOf: url)
            #expect(
                disk == original || disk == edited,
                "in place \(inPlace), power loss \(powerLoss), crash at operation \(n)")
        }
        #expect(completed, "fault sweep reaches a completed save")
        #expect(crashes >= 5)  // the save really went through several crash points
    }
}
