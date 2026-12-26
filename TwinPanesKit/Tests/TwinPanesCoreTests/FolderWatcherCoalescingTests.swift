import CoreServices
import Foundation
import Testing

@testable import TwinPanesCore

/// How FolderWatcher turns FSEvents deliveries into changes (D40, docs/spec/browser.md#folder-listing-sorting-and-live-updates), on synthetic events.
@Suite struct FolderWatcherCoalescingTests {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent(
            "FolderWatcherCoalescingTests-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// FSEvents answers 0 when it can't be reached, and replaying from 0 is all history.
    @Test func anUnknownCurrentEventStartsFromNow() {
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
        #expect(FolderWatcher.startID(current: 0) == now)
        #expect(FolderWatcher.startID(current: 42) == 42)
    }

    /// The coalescing rules, on synthetic events.
    @Test func droppedEventsOrTooManyNamesMeanListingAgain() {
        defer { try? FileManager.default.removeItem(at: dir) }
        let watcher = FolderWatcher(folder: dir, overflow: 3) { _ in }
        let path = watcher.path
        let file = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)
        let names = (0..<3).map { "\(path)/f\($0)" }
        #expect(
            watcher.change(paths: names, flags: [file, file, file]) == .names(["f0", "f1", "f2"]))
        #expect(
            watcher.change(paths: names + ["\(path)/f3"], flags: Array(repeating: file, count: 4))
                == .relist)
        let dropped = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        #expect(watcher.change(paths: [path], flags: [dropped]) == .relist)
        #expect(watcher.change(paths: ["/"], flags: [dropped]) == .relist)  // an ancestor
        // Below it: only the subfolder itself is read again.
        #expect(watcher.change(paths: ["\(path)/sub/"], flags: [dropped]) == .names(["sub"]))
        let kernel = FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped)
        #expect(watcher.change(paths: ["/elsewhere"], flags: [kernel]) == .relist)
        #expect(watcher.change(paths: ["\(path)/sub/x"], flags: [file]) == nil)
        let root = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
        #expect(watcher.change(paths: [path], flags: [root]) == .folderGone)
        let replayed = FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone)
        #expect(watcher.change(paths: ["\(path)/f0"], flags: [replayed]) == nil)
    }
}
