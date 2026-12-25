import Foundation
import Synchronization

/// Following a file as it is written (docs/spec/storage.md#following-a-file): the file is
/// read off the main actor, one look at a time, and a clean session takes what it finds.
extension EditorSession {
    public var isFollowing: Bool { follower != nil }

    /// Turns following on or off. On, the file is looked at at once.
    public func setFollowing(_ following: Bool) {
        guard following != isFollowing, !isClosed else { return }
        if following {
            watcher?.stop()
            let follower = FileFollower(interval: followInterval) { [weak self] in
                self?.fileMayHaveChanged()
            }
            self.follower = follower
            follower.follow(url)
            lookForFollowedChanges()
        } else {
            stopFollowing()
            watcher?.watch(url)
            // The follower may not have reported the last write yet.
            fileMayHaveChanged()
        }
    }

    /// Stops the follower without looking at the file.
    func stopFollowing() {
        follower?.stop()
        follower = nil
        appendProbe = nil
    }

    /// Reads the file as it is now, unless a look is under way: then one more follows it.
    func lookForFollowedChanges() {
        guard isFollowing, !isDirty, !isSaving else { return }
        guard followLook == nil else { return changeArrivedWhileLooking = true }
        let (url, buffer, probe) = (url, buffer, appendProbe)
        let expected = identity
        followLook = Task {
            let found = await FollowedRead().read(at: url, loadedAs: expected, probe: probe)
            self.followLook = nil
            // Edited, saved or reloaded meanwhile: what was found may be out of date.
            if self.buffer === buffer && self.url == url && self.identity == expected {
                self.take(found)
            }
            if self.changeArrivedWhileLooking {
                self.changeArrivedWhileLooking = false
                self.lookForFollowedChanges()
            }
        }
    }

    /// Nil means the file couldn't be opened.
    private func take(_ found: FollowedFile?) {
        guard isFollowing, !isClosed, !isDirty, !isSaving else { return }
        guard let found else {
            guard fileState != .deleted, !FileManager.default.fileExists(atPath: url.path) else {
                return
            }
            fileState = .deleted
            return notify(.fileChanged)
        }
        appendProbe = found.probe
        guard let source = found.source else {
            if fileState != .unchanged {
                fileState = .unchanged
                notify(.fileChanged)
            }
            return
        }
        fileState = .unchanged
        lastOutsideChange = nil
        // After a save the buffer's original pieces still read the file as it was opened,
        // which the saved file, and so an append to it, need not continue.
        let isFromOpened = savedTree.isSameVersion(as: buffer.openedTree)
        adopt(
            source, keepingLineage: found.isAppend && isFromOpened,
            keepingHistory: found.isAppend)
    }
}

/// The checked continuation orders the worker's writes before adoption, but Thread
/// Sanitizer can miss that edge (#396). Publish the completed read under a per-look
/// lock so it sees the ordering of the new ByteSource's initialization too.
private final class FollowedRead: Sendable {
    private let result = Mutex<FollowedFile?>(nil)

    @MainActor
    func read(
        at url: URL, loadedAs identity: FileIdentity, probe: AppendProbe?
    ) async -> FollowedFile? {
        try? await EditorSession.offMain {
            let found = try FollowedFile(at: url, loadedAs: identity, probe: probe)
            self.result.withLock { $0 = found }
        }
        return result.withLock { $0 }
    }
}

/// What one look at a followed file found. Blocks on I/O.
private struct FollowedFile: Sendable {
    /// The file opened afresh; nil when it is still the version the session loaded.
    let source: ByteSource?
    let probe: AppendProbe
    /// The loaded version is a prefix of `source`, as far as the probe can tell.
    let isAppend: Bool

    init(at url: URL, loadedAs identity: FileIdentity, probe previous: AppendProbe?) throws {
        let source = try ByteSource(url: url)
        let isUnchanged = source.identity.isUnchanged(from: identity)
        if isUnchanged, let previous, previous.identity.isUnchanged(from: identity) {
            (self.source, probe, isAppend) = (nil, previous, false)
            return
        }
        probe = try AppendProbe(of: source)
        self.source = isUnchanged ? nil : source
        let isProbed = previous?.identity.isUnchanged(from: identity) == true
        isAppend = try !isUnchanged && isProbed && previous?.isAppendedTo(by: source) == true
    }
}
