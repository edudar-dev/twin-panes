import Foundation

/// Word boundaries within one row, in UTF-16 units: a word is a run of letters, digits and
/// underscores, a run of other characters is one too, and spaces are runs of their own.
enum VirtualTextWords {
    private enum Kind { case word, space, other }
    private typealias Cluster = (kind: Kind, units: Range<Int>)

    /// The run holding the character at `unit`, or the last one when `unit` is the end.
    static func range(around unit: Int, in text: String) -> Range<Int> {
        let clusters = clusters(of: text)
        guard
            let index = clusters.firstIndex(where: { $0.units.upperBound > unit })
                ?? clusters.indices.last
        else { return 0..<0 }
        var first = index
        var last = index
        while first > 0, clusters[first - 1].kind == clusters[index].kind { first -= 1 }
        while last + 1 < clusters.count, clusters[last + 1].kind == clusters[index].kind {
            last += 1
        }
        return clusters[first].units.lowerBound..<clusters[last].units.upperBound
    }

    /// Where the word motion forwards from `unit` ends: after spaces, after one run.
    static func end(after unit: Int, in text: String) -> Int {
        let clusters = clusters(of: text)
        var index = clusters.firstIndex { $0.units.upperBound > unit } ?? clusters.count
        while index < clusters.count, clusters[index].kind == .space { index += 1 }
        guard index < clusters.count else { return clusters.last?.units.upperBound ?? 0 }
        let kind = clusters[index].kind
        while index < clusters.count, clusters[index].kind == kind { index += 1 }
        return clusters[index - 1].units.upperBound
    }

    /// Where the word motion backwards from `unit` ends.
    static func start(before unit: Int, in text: String) -> Int {
        let clusters = clusters(of: text)
        var index = (clusters.lastIndex { $0.units.lowerBound < unit } ?? -1)
        while index >= 0, clusters[index].kind == .space { index -= 1 }
        guard index >= 0 else { return 0 }
        let kind = clusters[index].kind
        while index >= 0, clusters[index].kind == kind { index -= 1 }
        return clusters[index + 1].units.lowerBound
    }

    private static func clusters(of text: String) -> [Cluster] {
        var clusters: [Cluster] = []
        var start = 0
        for character in text {
            let end = start + character.utf16.count
            clusters.append((kind(of: character), start..<end))
            start = end
        }
        return clusters
    }

    private static func kind(of character: Character) -> Kind {
        if character.isWhitespace { return .space }
        guard let scalar = character.unicodeScalars.first else { return .other }
        let isWordCharacter =
            scalar.properties.isAlphabetic || scalar.properties.numericType != nil
            || scalar == "_"
        return isWordCharacter ? .word : .other
    }
}
