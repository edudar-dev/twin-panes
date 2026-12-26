import AppKit
import TwinPanesCore

/// A tab, weakly, for work off the main actor to hand its result back to.
final class WeakItem: Sendable {
    @MainActor weak var item: BrowserItem?
    @MainActor init(_ item: BrowserItem) { self.item = item }
}

/// Holds the last reference to something big, so it's freed wherever `empty()` runs.
final class Garbage<Value>: @unchecked Sendable {
    private var value: Value?
    init(_ value: Value) { self.value = value }
    func empty() { value = nil }
}

/// Live updates (D40, docs/spec/browser.md#folder-listing-sorting-and-live-updates): the shown folder is watched with FSEvents, and
/// what changed is read again off the main actor and merged into the rows through the
/// same pipeline as the listing, so the order and the selection hold.
extension BrowserItem {
    /// Makes the watcher and returns what starts it, for the lister to run off the main
    /// actor before it reads the folder: what changes from then on is replayed.
    func startWatching() -> @Sendable () -> Void {
        let wanted = generation
        let watcher = FolderWatcher(folder: folder) { [weak self] change in
            guard let self, self.generation == wanted else { return }
            self.folderChanged(change)
        }
        self.watcher = watcher
        return {
            watcher.recordStart()
            watcher.startSoon()
        }
    }

    func folderChanged(_ change: FolderWatcher.Change) {
        let step = StepTiming.start("folder changed")
        defer { step?.end() }
        switch change {
        case .names(let names):
            // A queued scan can absorb the change without reading the name again.
            IconCache.shared.forget(names, in: folder)
            // The lister may still deliver these: read them once it's done instead.
            if isListing || isRelisting {
                guard !relistRequested else { return }
                changedWhileListing.formUnion(names)
                if changedWhileListing.count > 1_000 {
                    changedWhileListing = []
                    relistRequested = true
                }
            } else {
                read(names)
            }
        case .relist:
            // The listing running now would land on top of a re-list's rows: list again
            // once it's done instead.
            if isListing { relistRequested = true } else { relist() }
        case .folderGone:
            leaveVanishedFolder()
        }
    }

    func readChangedWhileListing() {
        guard !isRelisting else { return }
        if relistRequested || changedWhileListing.count > 1_000 {
            relistRequested = false
            changedWhileListing = []
            relist()
            return
        }
        guard !changedWhileListing.isEmpty else { return }
        let names = changedWhileListing
        changedWhileListing = []
        read(names)
    }

    /// Reads `names` again: present ones replace their old versions, missing ones go.
    func read(_ names: Set<String>) {
        let wanted = generation
        let folder = self.folder
        let activeScope = self.scope
        readSequence += 1
        let seq = readSequence
        for name in names {
            latestReadSequence[name] = seq
        }
        readsInFlight += 1
        // Only a weak box crosses: even `self?` held over the hop would keep a closed
        // tab alive until the main actor ran it.
        let box = WeakItem(self)
        Task.detached(priority: .userInitiated) {
            let entries = withExtendedLifetime(activeScope) {
                names.compactMap {
                    DirectoryReader.entryIfPresent(folder.appendingPathComponent($0))
                }
            }
            await MainActor.run {
                box.item?.readFinished(names, entries, generation: wanted, sequence: seq)
            }
        }
    }

    func readFinished(
        _ names: Set<String>, _ entries: [DirectoryEntry], generation wanted: Int, sequence seq: Int
    ) {
        guard generation == wanted else { return }
        let activeNames = names.filter { latestReadSequence[$0] == seq }
        for name in activeNames {
            latestReadSequence.removeValue(forKey: name)
        }
        let activeEntries = entries.filter { activeNames.contains($0.name) }
        apply(removing: activeNames, adding: activeEntries)
    }

    /// FSEvents lost track: list the whole folder again in the background and swap it
    /// in as one update, so the rows never empty out and the selection holds. FSEvents
    /// says so to every stream when heavy activity anywhere overflows it, so re-lists
    /// run one at a time, and requests meanwhile become a single one after a pause.
    func relist() {
        guard !isRelisting else {
            relistRequested = true
            return
        }
        isRelisting = true
        changedWhileListing = []  // the new scan covers changes before it started
        relistsStarted += 1
        let wanted = generation
        let activeScope = self.scope
        let lister = FolderLister(folder: folder)
        self.relistLister = lister
        var all: [DirectoryEntry] = []
        readsInFlight += 1
        lister.start { [weak self] event in
            withExtendedLifetime(activeScope) {
                guard let self, self.generation == wanted else { return }
                switch event {
                case .batch(let batch):
                    all += batch
                    return
                case .done:
                    self.relistLister = nil
                    self.publishRelist(all, generation: wanted)
                case .failed(let error):
                    self.relistLister = nil
                    switch error {
                    case .notFound:
                        self.leaveVanishedFolder()
                    case .needsAccess:
                        self.readsInFlight -= 1
                        self.watcher?.stop()
                        self.watcher = nil
                        self.relistRequested = false
                        self.isRelisting = false
                        self.needsAccess = true
                        self.listingFinished()
                    case .notAFolder, .failed:
                        self.notice = "Can’t list “\(self.folder.path)”: \(error)"
                        self.relistFinished(generation: wanted)
                        self.apply(removing: [], adding: [])
                    }
                }
            }
        }
    }

    /// Publishes the completed snapshot through the listing pipeline.
    func publishRelist(_ all: [DirectoryEntry], generation wanted: Int) {
        // Reads started before the scan must not overwrite it if they finish late.
        let obsolete = Garbage(latestReadSequence)
        latestReadSequence = [:]
        DispatchQueue.global(qos: .utility).async { obsolete.empty() }
        pendingReplacement = all  // swapped in off the main actor
        pendingBatch = PendingEntries()
        pendingRemovals = []
        pendingHasListed = false
        relistFinished(generation: wanted)
        readsInFlight -= 1
        applyPending()
    }

    static let relistPause: Duration = .seconds(1)

    private func relistFinished(generation wanted: Int) {
        isRelisting = false
        guard relistRequested else { return }
        relistRequested = false
        isRelisting = true  // until the pause is over, more requests wait too
        readsInFlight += 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.relistPause)
            guard let self, self.generation == wanted else { return }
            self.readsInFlight -= 1
            self.isRelisting = false
            self.relist()
        }
    }

    func apply(removing names: Set<String>, adding entries: [DirectoryEntry]) {
        readsInFlight -= 1
        pendingRemovals.formUnion(names)
        pendingBatch.supersede(names)
        pendingBatch.append(entries)
        if names.isEmpty && entries.isEmpty {
            if !isMerging { listingFinished() }
            return
        }
        applyPending()
    }

    /// The folder was deleted, moved or unmounted: go to the nearest folder above it
    /// that's still there, and say why.
    func leaveVanishedFolder() {
        let gone = folder
        var up = gone.deletingLastPathComponent()
        while up.path != "/", let problem = FolderLister.check(up), !problem.needsAccess {
            up = up.deletingLastPathComponent()
        }
        navigate(to: up, selecting: nil, recording: false, quietly: true)
        notice = "“\(gone.lastPathComponent)” is no longer there · showing \(up.path)"
        updateStatus()
    }
}
