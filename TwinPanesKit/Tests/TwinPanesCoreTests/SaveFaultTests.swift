import Foundation
import Testing

@testable import TwinPanesCore

/// The fault-injection gate for saving (PLAN.md §7): a kill or a power loss at every
/// operation of strategies A and B leaves the file with either its old or its new
/// contents, after recovery's rollback.
struct SaveFaultTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SaveFaultTests-\(UUID().uuidString)")
    let original = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// A fresh copy of the file (hard-linked for strategy B), its edited version and plan.
    func prepare(inPlace: Bool, lengthChange: Int) throws -> (URL, EditSnapshot, SavePlan, Data) {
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
        if lengthChange > 0 {
            try buffer.replace(
                buffer.length..<buffer.length, with: Data(repeating: 0xAB, count: lengthChange))
        } else if lengthChange < 0 {
            try buffer.replace(
                (buffer.length - UInt64(-lengthChange))..<buffer.length, with: Data())
        }
        let snapshot = buffer.snapshot()
        let plan = SavePlan(saved: opened, current: buffer.tree, diskMatchesSaved: true)
        return (url, snapshot, plan, try snapshot.read(0..<snapshot.length))
    }

    @Test(arguments: [false, true], [false, true])
    func everyCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        try checkCrashes(inPlace: inPlace, powerLoss: powerLoss, lengthChange: 0)
    }

    @Test(arguments: [false, true], [false, true])
    func everyGrowingCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        let growth = 20_000
        try checkCrashes(inPlace: inPlace, powerLoss: powerLoss, lengthChange: growth)
    }

    @Test(arguments: [false, true], [false, true])
    func everyShrinkingCrashLeavesOldOrNew(inPlace: Bool, powerLoss: Bool) throws {
        defer { cleanUp() }
        let removedTail = 20_000
        try checkCrashes(inPlace: inPlace, powerLoss: powerLoss, lengthChange: -removedTail)
    }

    func checkCrashes(inPlace: Bool, powerLoss: Bool, lengthChange: Int) throws {
        let journal = folder.appendingPathComponent(SaveJournal.fileName)
        var crashes = 0
        let maximumOperations = 80
        var completed = false
        for n in 1...maximumOperations {
            let (url, snapshot, plan, edited) = try prepare(
                inPlace: inPlace, lengthChange: lengthChange)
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
