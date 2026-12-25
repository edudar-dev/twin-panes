/// How a followed tail's newer text continues the one shown: what slid off its start and
/// what it has that the other did not, in UTF-16 units.
struct TailContinuation: Equatable {
    let dropped: Int
    /// In the newer text.
    let appended: Range<Int>

    /// Nil when `text` continues no end of `old`. Only a tail cut from a longer file may
    /// slide; otherwise `text` must begin with all of `old`. Linear in both lengths.
    init?(of old: String, in text: String, maySlide: Bool) {
        let old = Array(old.utf16)
        let text = Array(text.utf16)
        let overlap = Self.overlap(of: old, with: text)
        guard overlap > 0 || old.isEmpty, maySlide || overlap == old.count else { return nil }
        dropped = old.count - overlap
        appended = overlap..<text.count
    }

    /// The length of the longest end of `old` that begins `text`, by the Knuth-Morris-Pratt
    /// match of `text` as the pattern against `old`.
    private static func overlap(of old: [UInt16], with text: [UInt16]) -> Int {
        guard !text.isEmpty else { return 0 }
        var borders = [Int](repeating: 0, count: text.count)
        var matched = 0
        for index in 1..<text.count {
            while matched > 0 && text[index] != text[matched] { matched = borders[matched - 1] }
            if text[index] == text[matched] { matched += 1 }
            borders[index] = matched
        }
        matched = 0
        for unit in old {
            while matched > 0 && (matched == text.count || unit != text[matched]) {
                matched = borders[matched - 1]
            }
            if unit == text[matched] { matched += 1 }
        }
        return matched
    }
}
