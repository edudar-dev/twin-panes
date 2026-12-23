import Foundation
import Testing

@testable import TwinPanesCore

/// Following a file that another process writes (docs/spec/storage.md#following-a-file).
@MainActor
@Suite(.serialized) struct EditorSessionFollowingTests {
    private static let testInterval = Duration.milliseconds(10)
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorSessionFollowingTests-\(UUID().uuidString)")
    let url: URL

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("app.log")
        try Data("one\n".utf8).write(to: url)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func followingSession() throws -> EditorSession {
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        session.startWatching()
        session.followInterval = Self.testInterval
        session.setFollowing(true)
        return session
    }

    func close(_ session: EditorSession) {
        session.stopWatching()
        session.close()
        cleanUp()
    }

    func append(_ text: String, to target: URL? = nil) throws {
        let handle = try FileHandle(forWritingTo: target ?? url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func text(of session: EditorSession) throws -> String {
        String(decoding: try session.snapshot.read(0..<session.length), as: UTF8.self)
    }

    private final class Waiter {
        let signal = SearchSignal()
        var isDone = false
    }

    /// Returns once `condition` holds, checked at once and after every session change.
    func wait(_ session: EditorSession, until condition: @escaping @MainActor () -> Bool) async {
        let waiter = Waiter()
        let check: @MainActor () -> Void = {
            guard !waiter.isDone, condition() else { return }
            waiter.isDone = true
            waiter.signal.signal()
        }
        session.observe(waiter) { _ in check() }
        check()
        await waiter.signal.wait()
    }

    /// Lets the look that turning following on starts finish, so that it has its probe.
    func firstLook(_ session: EditorSession) async {
        await session.followLook?.value
    }

    @Test func anAppendKeepsTheBuffersLineage() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        let lineage = session.buffer.lineage
        try append("two\n")
        await wait(session) { session.length == 8 }
        #expect(try text(of: session) == "one\ntwo\n")
        #expect(session.buffer.lineage == lineage && !session.isDirty)
    }

    @Test func anAppendBeforeTheFirstLookIsNotTakenForOne() async throws {
        let session = try EditorSession(url: url)
        defer { close(session) }
        session.startWatching()
        session.followInterval = Self.testInterval
        let lineage = session.buffer.lineage
        try append("two\n")
        session.setFollowing(true)
        await wait(session) { session.length == 8 }
        #expect(session.buffer.lineage != lineage)
    }

    @Test func aTruncatedFileIsReloadedAndFollowed() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        let lineage = session.buffer.lineage
        try Data("x\n".utf8).write(to: url)
        await wait(session) { session.length == 2 }
        #expect(session.buffer.lineage != lineage)
        try append("y\n")
        await wait(session) { session.length == 4 }
        #expect(try text(of: session) == "x\ny\n")
    }

    /// Truncated and written past the old length before anyone looked.
    @Test func aLongerRewriteIsNotAnAppend() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        let lineage = session.buffer.lineage
        try Data("other line\n".utf8).write(to: url)
        await wait(session) { session.length == 11 }
        #expect(session.buffer.lineage != lineage)
    }

    @Test func aRotatedFileIsFollowedAtItsPath() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("app.log.1"))
        await wait(session) { session.fileState == .deleted }
        try Data("new\n".utf8).write(to: url)
        await wait(session) { (try? self.text(of: session)) == "new\n" }
        #expect(session.fileState == .unchanged)
        try append("more\n")
        await wait(session) { session.length == 9 }
    }

    @Test func unsavedEditsStayAndAreAskedAboutOnce() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        try session.replace(
            0..<1, with: Data("O".utf8), selectionBefore: 0..<1,
            selectionAfter: 1..<1)
        final class Count { var fileChanges = 0 }
        let count = Count()
        session.observe(count) { if $0 == .fileChanged { count.fileChanges += 1 } }
        try append("two\n")
        await wait(session) { session.fileState == .changed }
        try append("three\n")
        // A second report would have come by the time the follower's next one has.
        let sentinel = SearchSignal()
        let follower = FileFollower(interval: Self.testInterval * 3) { sentinel.signal() }
        follower.follow(url)
        defer { follower.stop() }
        try append("four\n")
        await sentinel.wait()
        #expect(try text(of: session) == "One\n" && session.isDirty)
        #expect(count.fileChanges == 1)
    }

    @Test func followingTakesUpOnceTheEditsAreUndone() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        try session.replace(
            0..<1, with: Data("O".utf8), selectionBefore: 0..<1,
            selectionAfter: 1..<1)
        try append("two\n")
        await wait(session) { session.fileState == .changed }
        _ = session.undo()
        await wait(session) { session.length == 8 }
        #expect(try text(of: session) == "one\ntwo\n" && session.fileState == .unchanged)
    }

    /// The buffer still reads the file as opened, which an append to the saved one is no
    /// longer a prefix of.
    @Test func theFirstAppendAfterASaveStartsANewLineage() async throws {
        let session = try EditorSession(
            url: url, sessionsRoot: folder.appendingPathComponent("Sessions"))
        defer { close(session) }
        session.startWatching()
        session.followInterval = Self.testInterval
        try session.replace(
            0..<2, with: Data(), selectionBefore: 0..<2, selectionAfter: 0..<0)
        try await session.save()
        session.setFollowing(true)
        await firstLook(session)
        let lineage = session.buffer.lineage
        try append("two\n")
        await wait(session) { session.length == 6 }
        #expect(session.buffer.lineage != lineage)

        let next = session.buffer.lineage
        await firstLook(session)
        try append("3\n")
        await wait(session) { session.length == 8 }
        #expect(session.buffer.lineage == next)
    }

    @Test func turningFollowingOffKeepsAChangeStillWaiting() async throws {
        let session = try followingSession()
        defer { close(session) }
        await firstLook(session)
        try append("two\n")
        session.setFollowing(false)
        await wait(session) { session.length == 8 }
    }

    @Test func followingOffLeavesTheOrdinaryWatch() async throws {
        let session = try followingSession()
        defer { close(session) }
        session.setFollowing(false)
        #expect(!session.isFollowing)
        try append("two\n")
        await wait(session) { session.length == 8 }
    }
}
