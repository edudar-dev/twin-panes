/// A Go to Line still to be made (D77, docs/spec/editors.md#read-only-large-text-viewer): asks where its caret goes, off
/// the main actor and one lookup at a time, again each time the index has moved on. Only
/// the newest target is ever answered.
@MainActor
final class LargeTextLineJump {
    /// Called once for a target, unless it is cancelled or replaced: with the caret's byte,
    /// nil if indexing ended short of its line, or why the text couldn't be read.
    var onEnd: (@MainActor (Result<UInt64?, any Error>) -> Void)?
    /// Still waited for.
    private(set) var target: LineColumn?

    private struct Question: Equatable {
        let content: LargeTextContent
        let target: LineColumn
        let extent: VirtualTextExtent
        let isIndexingOver: Bool

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.content === rhs.content && lhs.target == rhs.target && lhs.extent == rhs.extent
                && lhs.isIndexingOver == rhs.isIndexingOver
        }
    }

    private var wanted: Question?
    private var isAsking = false

    /// Replaces any earlier target. Nothing is asked before the next `look`.
    func start(to target: LineColumn) {
        cancel()
        self.target = target
    }

    /// Drops the target, so that an answer still on its way goes nowhere.
    func cancel() {
        target = nil
        wanted = nil
    }

    /// Asks `content` about the target, unless it has been asked as far as this already.
    /// `isIndexingOver` says that the index will get no further.
    func look(in content: LargeTextContent, isIndexingOver: Bool) {
        guard let target else { return }
        let question = Question(
            content: content, target: target, extent: content.extent,
            isIndexingOver: isIndexingOver)
        guard question != wanted else { return }
        wanted = question
        ask()
    }

    private func ask() {
        guard !isAsking, let question = wanted else { return }
        isAsking = true
        question.content.caretByte(at: question.target) { [weak self] result in
            guard let self else { return }
            isAsking = false
            take(result, to: question)
        }
    }

    private func take(_ result: Result<UInt64?, any Error>, to question: Question) {
        guard let wanted, wanted.content === question.content, wanted.target == question.target
        else { return ask() }
        // A caret found holds however far the index has got since; none found does not.
        if case .success(nil) = result {
            if wanted != question { return ask() }
            if !question.isIndexingOver { return }
        }
        cancel()
        onEnd?(result)
    }
}
