import AppKit
import Testing

@testable import EditorKit

/// `EditorTextSessionFuzzTests`, utf8 seed 2, never returns from TextKit 2 layout after
/// its operation 20 on macOS 26. These replay its operations 0 to 20 as a list, whole and
/// shortened, to find which of them the hang needs. CI runs each on its own.
@MainActor
@Suite(.serialized) struct EditorReloadHistoryTests {
    nonisolated static let seed: UInt64 = 2
    nonisolated static let reloadIndex = 20
    private static let compositionIndices: Set = [3, 8, 13]
    private static let historyStepIndices: Set = [1, 4, 9, 10, 11, 14, 18]
    private static let unitsBeforeReload = 134

    private static let reloadedBase64 =
        "DQoNCg0KDQ0KYWFhCmPkvaDwn5iACsOpCuS9oOS9oPCfmIBjCg3kvaBiw6ljYQoNw6kNCiAgYsOpYQ0K"
        + "DQrkvaAKYg3wn5iA5L2gICBhIPCfmIBhYw1iDQ3DqeS9oMO8DXgKDQrDvHgNCsOp5L2gCsOpDQphYgrk"
        + "vaDwn5iAYWMKeHjDqXhjY8OpYWJieAoKeA0KYw3wn5iA5L2g5L2gYXjwn5iACuS9oPCfmIBiY8Op8J+Y"
        + "gMOpY+S9oPCfmIANCvCfmIDkvaAKY+S9oGM="

    private static func recordedOperations() throws -> [FuzzOperation] {
        let reloaded = try #require(Data(base64Encoded: reloadedBase64))
        func range(_ location: Int, _ length: Int) -> NSRange {
            NSRange(location: location, length: length)
        }
        return [
            .returnKey(range(125, 3)), .undo, .type("\n", range(35, 3)),
            .commitComposition(marked: "ni", committed: "k", at: 60), .undo,
            .type("xy", range(36, 2)), .type("\r", range(111, 0)), .deleteBackward(range(46, 1)),
            .cancelComposition(marked: "n", at: 47), .undo, .undo, .undo,
            .type("a", range(11, 3)),
            .commitComposition(marked: "k", committed: "\u{4F60}", at: 86), .undo,
            .deleteBackward(range(125, 0)), .type("\r\n", range(60, 1)), .type("xy", range(61, 0)),
            .redo, .deleteBackward(range(115, 3)), .reloadFile(reloaded),
        ]
    }

    /// A shortened list leaves another text, so selections are brought inside it.
    private static func fitted(_ operation: FuzzOperation, to run: FuzzRun) -> FuzzOperation {
        let characters = run.shownCharacters
        func fit(_ selection: NSRange) -> NSRange {
            func boundary(_ unit: Int) -> Int {
                let bounded = min(unit, characters.length)
                let isInsidePair =
                    bounded > 0 && bounded < characters.length
                    && UTF16.isTrailSurrogate(characters.character(at: bounded))
                return isInsidePair ? bounded - 1 : bounded
            }
            let start = boundary(selection.location)
            return NSRange(location: start, length: boundary(NSMaxRange(selection)) - start)
        }
        func fit(_ location: Int) -> Int { fit(NSRange(location: location, length: 0)).location }
        switch operation {
        case .type(let text, let selection): return .type(text, fit(selection))
        case .deleteBackward(let selection): return .deleteBackward(fit(selection))
        case .returnKey(let selection): return .returnKey(fit(selection))
        case .commitComposition(let marked, let committed, let location):
            return .commitComposition(marked: marked, committed: committed, at: fit(location))
        case .cancelComposition(let marked, let location):
            return .cancelComposition(marked: marked, at: fit(location))
        default: return operation
        }
    }

    private func replay(_ indices: [Int], windowHeight: CGFloat? = nil) async throws {
        let run = FuzzRun(file: FuzzFile.all[0], seed: Self.seed)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        try await run.start()
        if let windowHeight { run.setWindowHeight(windowHeight) }
        let operations = try Self.recordedOperations()
        for index in indices {
            if index == Self.reloadIndex, indices.count == operations.count {
                #expect(run.shownCharacters.length == Self.unitsBeforeReload)
            }
            let operation = Self.fitted(operations[index], to: run)
            traceFuzzStep("replay operation \(index): \(operation)")
            try await run.perform(operation)
            #expect(try run.firstMismatch() == nil)
            traceFuzzStep("replay operation \(index): done")
        }
    }

    private static let all = Array(0...reloadIndex)

    @Test func fullHistory() async throws {
        try await replay(Self.all)
    }

    private static let mediumWindowHeight: CGFloat = 200
    private static let tallWindowHeight: CGFloat = 400

    @Test func fullHistoryInAMediumWindow() async throws {
        try await replay(Self.all, windowHeight: Self.mediumWindowHeight)
    }

    @Test func fullHistoryInATallWindow() async throws {
        try await replay(Self.all, windowHeight: Self.tallWindowHeight)
    }

    @Test func withoutCompositions() async throws {
        try await replay(Self.all.filter { !Self.compositionIndices.contains($0) })
    }

    @Test func withoutUndoAndRedo() async throws {
        try await replay(Self.all.filter { !Self.historyStepIndices.contains($0) })
    }

    @Test func fromOperationTwelve() async throws {
        try await replay(Array(12...Self.reloadIndex))
    }

    @Test func fromOperationFifteen() async throws {
        try await replay(Array(15...Self.reloadIndex))
    }

    @Test func lastTwoOperations() async throws {
        try await replay(Array(19...Self.reloadIndex))
    }

    @Test func reloadOnly() async throws {
        try await replay([Self.reloadIndex])
    }

    private static let scrolledLineCount = 200
    private static let scrolledWindowSize = NSSize(width: 600, height: 400)

    @Test func aReloadKeepsTheScrollPosition() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditorReloadHistoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("scrolled.txt")
        let lines = (0..<Self.scrolledLineCount).map { "line \($0)\n" }
        try Data(lines.joined().utf8).write(to: url)
        let item = try EditorItem(url: url)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.scrolledWindowSize),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = item.viewController
        window.setContentSize(Self.scrolledWindowSize)
        item.setMode(.text)
        await item.finishTextLoad()
        window.layoutIfNeeded()
        let textView = try #require(item.textView)
        let middle = lines.prefix(Self.scrolledLineCount / 2).joined().utf16.count
        textView.scrollRangeToVisible(NSRange(location: middle, length: 0))
        window.layoutIfNeeded()
        let clipView = try #require(textView.enclosingScrollView?.contentView)
        let before = clipView.bounds.origin.y
        try #require(before > 0)
        try Data((lines.joined() + "added\n").utf8).write(to: url)
        try item.session.reloadDiscardingEdits()
        await item.finishTextLoad()
        window.layoutIfNeeded()
        traceFuzzStep(
            "scroll position: \(before) before the reload, \(clipView.bounds.origin.y) after")
        #expect(clipView.bounds.origin.y == before)
    }

    /// The same operations as the fuzz test chooses them, without its earlier seed.
    @Test func chosenByTheSeed() async throws {
        let run = FuzzRun(file: FuzzFile.all[0], seed: Self.seed)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        try await run.start()
        for index in Self.all {
            let operation = run.nextOperation()
            traceFuzzStep("seed operation \(index): \(operation)")
            try await run.perform(operation)
            #expect(try run.firstMismatch() == nil)
            traceFuzzStep("seed operation \(index): done")
        }
    }
}
