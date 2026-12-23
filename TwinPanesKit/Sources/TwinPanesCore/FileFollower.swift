import Foundation

/// Follows the file at one path while it is written (docs/spec/storage.md#following-a-file):
/// a burst of writes is reported once per `interval`, a path whose file was replaced is
/// watched again, and a path whose file is gone is looked for until it returns. The owner
/// reads the file to learn what changed.
@MainActor
public final class FileFollower {
    public nonisolated static let interval = Duration.milliseconds(100)
    public nonisolated static let missingPollInterval = Duration.milliseconds(500)

    private let interval: Duration
    private let missingPollInterval: Duration
    private let onChange: @MainActor () -> Void
    private var url: URL?
    private lazy var watcher = FileWatcher { [weak self] in self?.fileEvent() }
    /// Moves on with `follow(_:)` and `stop()`, so that work scheduled before is dropped.
    private var generation = 0
    private var isReportPending = false

    /// The intervals stand in for the defaults in tests.
    public init(
        interval: Duration = FileFollower.interval,
        missingPollInterval: Duration = FileFollower.missingPollInterval,
        onChange: @escaping @MainActor () -> Void
    ) {
        self.interval = interval
        self.missingPollInterval = missingPollInterval
        self.onChange = onChange
    }

    /// Follows the file at `url` from now on, instead of any earlier one.
    public func follow(_ url: URL) {
        stop()
        self.url = url
        if !watcher.watch(url) { lookAgainLater() }
    }

    public func stop() {
        generation += 1
        isReportPending = false
        url = nil
        watcher.stop()
    }

    private func fileEvent() {
        guard !isReportPending else { return }
        isReportPending = true
        after(interval) { $0.report() }
    }

    private func report() {
        guard let url else { return }
        isReportPending = false
        // Re-armed before the owner reads, so that a write after the read is seen.
        let isThere = watcher.watch(url)
        let reported = generation
        onChange()
        if !isThere && reported == generation { lookAgainLater() }
    }

    private func lookAgainLater() {
        after(missingPollInterval) { follower in
            guard let url = follower.url else { return }
            if follower.watcher.watch(url) {
                follower.onChange()
            } else {
                follower.lookAgainLater()
            }
        }
    }

    private func after(_ delay: Duration, _ body: @escaping @MainActor (FileFollower) -> Void) {
        let scheduled = generation
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, scheduled == generation else { return }
            body(self)
        }
    }
}
