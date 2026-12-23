import Foundation

/// Following a file as it is written (docs/spec/storage.md#following-a-file): the file is
/// read off the main actor, one look at a time, and a clean session takes what it finds.
extension EditorSession {
    public var isFollowing: Bool { follower != nil }

    /// Turns following on or off. On, the file is looked at at once.
    public func setFollowing(_ following: Bool) {
        guard following != isFollowing, !isClosed else { return }
        if following {
            watcher?.stop()
            let follower = FileFollower(
                interval: followInterval, missingPollInterval: followInterval
            ) { [weak self] in self?.fileMayHaveChanged() }
            self.follower = follower
            follower.follow(url)
            lookForFollowedChanges()
        } else {
            follower?.stop()
            follower = nil
            appendProbe = nil
            watcher?.watch(url)
        }
    }

    /// Reads the file as it is now, unless a look is under way: then one more follows it.
    func lookForFollowedChanges() {
        guard isFollowing, !isDirty, !isSaving else { return }
        guard followLook == nil else { return changeArrivedWhileLooking = true }
        let (url, buffer, probe) = (url, buffer, appendProbe)
        let expected = identity
        followLook = Task {
            let found = try? await Self.offMain {
                try FollowedFile(at: url, loadedAs: expected, probe: probe)
            }
            self.followLook = nil
            // Edited, saved or reloaded meanwhile: what was found may be out of date.
            if self.buffer === buffer && self.url == url { self.take(found) }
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
        adopt(source, keepingLineage: found.isAppend)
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
