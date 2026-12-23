import Foundation

/// Outside changes to the session's file (D36,
/// docs/spec/storage.md#crash-recovery-and-external-change-detection).
extension EditorSession {
    /// Starts watching the file; called once the session is set up.
    public func startWatching() {
        if watcher == nil {
            watcher = FileWatcher { [weak self] in self?.fileMayHaveChanged() }
        }
        watcher?.watch(url)
    }

    /// Stops watching (the tab closed).
    public func stopWatching() {
        setFollowing(false)
        watcher?.stop()
        watcher = nil
    }

    /// Looks at the file after an event: nothing if it's what the session last opened or
    /// saved (its own saves raise nothing); a clean session reloads; one with unsaved
    /// edits reports `.fileChanged`, its edits safe on the clone.
    func fileMayHaveChanged() {
        guard watcher != nil || follower != nil else { return }
        guard !isSaving else { return changeArrivedWhileSaving = true }
        // The follower looks after its own watch, and reads a clean session's file itself.
        if isFollowing {
            guard isDirty else { return lookForFollowedChanges() }
        } else {
            watcher?.watch(url)  // the path may have a new inode now
        }
        guard let now = try? FileIdentity(url: url) else {
            guard fileState != .deleted else { return }
            fileState = .deleted
            return notify(.fileChanged)
        }
        guard !now.isUnchanged(from: identity) else { return }  // our own save, or a touch
        guard isDirty else {
            try? reloadFromDisk()
            fileState = .unchanged
            return
        }
        guard fileState != .changed || now != lastOutsideChange else { return }
        lastOutsideChange = now
        // A followed file changes over and over; the edits' own copy needs asking once.
        if isFollowing && fileState == .changed && !readsLiveFile { return }
        fileState = .changed
        notify(.fileChanged)
    }

    /// Drops the unsaved edits and reads the file as it is now (Reload in the sheet).
    public func reloadDiscardingEdits() throws {
        guard !isSaving else { throw EditorSessionError.saveInProgress }
        try reloadFromDisk()
        fileState = .unchanged
        lastOutsideChange = nil
        rewatch()
    }

    /// Points whichever watch is in use at the file now at `url`.
    func rewatch() {
        if let follower {
            follower.follow(url)
        } else {
            watcher?.watch(url)
        }
    }

    /// A save landed: the file is ours again; watch its new inode.
    func fileWasSaved() {
        fileState = .unchanged
        lastOutsideChange = nil
        rewatch()
    }
}
