import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    func saveProgress(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "smoke-progress-\(UUID().uuidString).bin")
        let fs = FlushPausedFileSystem()
        defer { fs.release(); try? FileManager.default.removeItem(at: url) }
        do {
            let rewriteLength = 256 * 1024 * 1024
            try await Task.detached {
                let chunkSize = 1024 * 1024
                let chunk = Data(repeating: 0x11, count: chunkSize)
                try Data().write(to: url)
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                for _ in 0..<(rewriteLength / chunkSize) { try handle.write(contentsOf: chunk) }
            }.value
            let session = try EditorSession(url: url, saver: Saver(fileSystem: fs))
            let item = HexEditorItem(session: session)
            guard let controller = window.windowController as? MainWindowController else {
                return check(false, "save progress has a main window")
            }
            controller.layout.insert(item, in: .leftPanel)
            controller.layout.activate(.leftPanel)
            defer { item.willClose(); controller.layout.remove(item.id) }
            await settle()
            window.makeFirstResponder(item.preferredFirstResponder)
            item.hexView.insertText("AB")
            let outcome = ProgressSaveOutcome()
            let started = ContinuousClock.now
            let saving = Task {
                do { try await item.save() } catch { outcome.error = error }
                outcome.finished = true
            }
            await waitFor { session.saveProgress == 1 || outcome.finished }
            let displayed = status(of: controller)
            fs.release()
            await saving.value
            print("  info inserting at the start of 256 MiB took \(started.duration(to: .now))")
            check(
                outcome.error == nil,
                "progress save completes: \(String(describing: outcome.error))")
            check(
                displayed.contains("Saving… 100%"),
                "the real status line shows save percentage: \(displayed)")
            check(
                !status(of: controller).contains("Saving"),
                "completed save clears progress from the status line")
        } catch { check(false, "save progress setup: \(error)") }
    }
}

@MainActor
private final class ProgressSaveOutcome {
    var error: Error?
    var finished = false
}

/// Holds only the background flush so the main actor can inspect real save progress.
private final class FlushPausedFileSystem: FileSystem {
    private let real = RealFileSystem()
    private let gate = DispatchSemaphore(value: 0)
    func release() { gate.signal() }
    func replacementDirectory(for url: URL) throws -> URL {
        try real.replacementDirectory(for: url)
    }
    func clone(_ source: URL, to destination: URL) throws {
        try real.clone(source, to: destination)
    }
    func copy(_ source: URL, to destination: URL) throws { try real.copy(source, to: destination) }
    func availableCapacity(for url: URL) -> UInt64? { real.availableCapacity(for: url) }
    func openForWriting(_ url: URL) throws -> Int32 { try real.openForWriting(url) }
    func create(_ url: URL) throws -> Int32 { try real.create(url) }
    func move(_ source: URL, to destination: URL) throws { try real.move(source, to: destination) }
    func write(_ data: Data, to descriptor: Int32, at offset: UInt64, path: String) throws {
        try real.write(data, to: descriptor, at: offset, path: path)
    }
    func truncate(_ descriptor: Int32, to length: UInt64, path: String) throws {
        try real.truncate(descriptor, to: length, path: path)
    }
    func fullSync(_ descriptor: Int32, path: String) throws {
        gate.wait()
        try real.fullSync(descriptor, path: path)
    }
    func close(_ descriptor: Int32) { real.close(descriptor) }
    func replaceItem(at url: URL, with staged: URL) throws {
        try real.replaceItem(at: url, with: staged)
    }
    func removeItem(at url: URL) { real.removeItem(at: url) }
}
