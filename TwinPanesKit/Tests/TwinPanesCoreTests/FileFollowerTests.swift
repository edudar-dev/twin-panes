import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
@Suite(.serialized) struct FileFollowerTests {
    private static let interval = Duration.milliseconds(20)
    private static let writesInABurst = 20

    @Test func aBurstOfWritesIsReportedOnce() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileFollowerTests-\(UUID().uuidString)")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        final class Count { var reports = 0 }
        let count = Count()
        let reported = SearchSignal()
        let follower = FileFollower(interval: Self.interval) {
            count.reports += 1
            reported.signal()
        }
        defer { follower.stop() }
        follower.follow(url)
        let handle = try FileHandle(forWritingTo: url)
        for _ in 0..<Self.writesInABurst { try handle.write(contentsOf: Data("x\n".utf8)) }
        try handle.close()
        await reported.wait()
        #expect(count.reports == 1)
    }
}
