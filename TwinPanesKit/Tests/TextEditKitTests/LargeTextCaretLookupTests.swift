import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

private let text = Data("one\ntwo\nthree\n".utf8)

@Suite @MainActor final class LargeTextCaretLookupTests {
    private let queue = DispatchQueue(label: "LargeTextCaretLookupTests")
    private let lookup = LargeTextCaretLookup()
    private var answers: [LargeTextCaretReport] = []
    private let source = InMemoryFile(data: text)
    private var scanner = SparseLineScanner(
        EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0))
    private lazy var content = LargeTextContent(
        source: source, index: scanner.index, lookupQueue: queue)

    init() {
        lookup.onAnswer = { [weak self] result in
            if case .success(let report) = result { self?.answers.append(report) }
        }
    }

    /// Returns once a lookup and any it led to have answered.
    private func settle() async {
        for _ in 0..<2 {
            await withCheckedContinuation { done in
                queue.async { DispatchQueue.main.async { done.resume() } }
            }
        }
    }

    private func index() throws {
        try scanner.scanChunk(of: source)
        content.update(scanner.index)
    }

    @Test func onlyTheNewestQuestionIsAnswered() async throws {
        try index()
        queue.suspend()
        lookup.look(at: 1..<1, in: content)
        lookup.look(at: 4..<4, in: content)
        lookup.look(at: 9..<9, in: content)
        queue.resume()
        await settle()
        #expect(answers.map(\.position) == [.known(line: 3, column: 2, isColumnTruncated: false)])
    }

    @Test func aCancelledQuestionIsNotAnswered() async throws {
        try index()
        queue.suspend()
        lookup.look(at: 1..<1, in: content)
        lookup.cancel()
        queue.resume()
        await settle()
        #expect(answers.isEmpty)
    }

    @Test func aQuestionIsAskedAgainOnlyOnceTheIndexReachesIt() async throws {
        lookup.look(at: 4..<4, in: content)
        await settle()
        lookup.look(at: 4..<4, in: content)
        await settle()
        #expect(answers.map(\.position) == [.pending])
        try index()
        lookup.look(at: 4..<4, in: content)
        await settle()
        #expect(answers.last?.position == .known(line: 2, column: 1, isColumnTruncated: false))
        #expect(answers.count == 2)
    }
}
