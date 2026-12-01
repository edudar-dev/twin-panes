import Foundation
import Testing

@testable import TwinPanesCore

/// Entries waiting for a merge, with live updates superseding older copies (D-f).
@Suite struct PendingEntriesTests {
    static func entry(_ name: String, size: UInt64 = 1) -> DirectoryEntry {
        DirectoryEntry(
            url: URL(fileURLWithPath: "/tmp/pending/\(name)"), name: name, isDirectory: false,
            isPackage: false, isSymbolicLink: false, isHidden: false, size: size, modified: nil,
            type: .data)
    }

    @Test func appendedEntriesResolveInArrivalOrder() {
        var pending = PendingEntries([Self.entry("b"), Self.entry("a")])
        pending.append([Self.entry("c")])
        #expect(pending.resolved().map(\.name) == ["b", "a", "c"])
        #expect(pending.count == 3)
    }

    @Test func supersedingDropsTheCopiesThatArrivedBefore() {
        var pending = PendingEntries([Self.entry("a"), Self.entry("b"), Self.entry("a")])
        pending.supersede(["a"])
        #expect(pending.resolved().map(\.name) == ["b"])
    }

    @Test func copiesAppendedAfterSupersedingStay() {
        var pending = PendingEntries([Self.entry("a", size: 1)])
        pending.supersede(["a"])
        pending.append([Self.entry("a", size: 2)])
        #expect(pending.resolved().map(\.size) == [2])
    }

    @Test func supersedingAgainDropsTheCopiesBetween() {
        var pending = PendingEntries([Self.entry("a", size: 1)])
        pending.supersede(["a"])
        pending.append([Self.entry("a", size: 2), Self.entry("b")])
        pending.supersede(["a"])
        pending.append([Self.entry("a", size: 3)])
        #expect(pending.resolved().map(\.size) == [1, 3])
        #expect(pending.resolved().map(\.name) == ["b", "a"])
    }

    @Test func supersededNamesAloneLeaveItEmpty() {
        var pending = PendingEntries()
        pending.supersede(["a"])
        #expect(pending.isEmpty)
        pending.append([Self.entry("a")])
        #expect(!pending.isEmpty)
    }
}
