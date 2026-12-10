import TwinPanesCore

/// Looks up what the status line says of the selection, off the main actor and one lookup at
/// a time, so that a drag queues none. Only the newest question is ever answered.
@MainActor
final class LargeTextCaretLookup {
    var onAnswer: (@MainActor (Result<LargeTextCaretReport, any Error>) -> Void)?

    private struct Question: Equatable {
        let content: LargeTextContent
        let selected: Range<UInt64>
        /// Without it the position is pending, so its change is worth another lookup.
        let isNumbered: Bool

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.content === rhs.content && lhs.selected == rhs.selected
                && lhs.isNumbered == rhs.isNumbered
        }
    }

    private var wanted: Question?
    private var isAsking = false

    /// Asks about `selected` of `content`'s text. The same question again is not asked
    /// twice, unless the index has since reached the selection.
    func look(at selected: Range<UInt64>, in content: LargeTextContent) {
        let question = Question(
            content: content, selected: selected,
            isNumbered: content.extent.isNumbered(selected.lowerBound))
        guard question != wanted else { return }
        wanted = question
        ask()
    }

    /// Drops the question, so that its answer goes nowhere and it may be asked afresh.
    func cancel() {
        wanted = nil
    }

    private func ask() {
        guard !isAsking, let question = wanted else { return }
        isAsking = true
        question.content.caretReport(selecting: question.selected) { [weak self] result in
            guard let self else { return }
            isAsking = false
            if question == wanted { onAnswer?(result) } else { ask() }
        }
    }
}
