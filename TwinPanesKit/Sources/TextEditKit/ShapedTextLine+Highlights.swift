import CoreText
import Foundation

extension ShapedTextLine {
    /// The union of the caret offsets of every grapheme cluster that `units` touch. In
    /// bidirectional text a range need not be shown in one piece (D77, docs/spec/editors.md#read-only-large-text-viewer), so one rectangle from its start to its end would be wrong.
    static func extents(
        of units: [Range<Int>], in line: CTLine, text: String
    ) -> [Range<CGFloat>] {
        guard !units.isEmpty else { return [] }
        let string = text as NSString
        // For each unit of a marked cluster, where that cluster begins. An array, as it is
        // read twice per character of the row.
        var clusterStart = [Int?](repeating: nil, count: string.length)
        for range in units {
            let inside = range.clamped(to: 0..<string.length)
            var unit = inside.lowerBound
            while unit < inside.upperBound {
                let cluster = string.rangeOfComposedCharacterSequence(at: unit)
                for index in cluster.location..<NSMaxRange(cluster) {
                    clusterStart[index] = cluster.location
                }
                unit = NSMaxRange(cluster)
            }
        }
        // Each cluster has a caret at either edge.
        var clusters: [Int: ClosedRange<CGFloat>] = [:]
        CTLineEnumerateCaretOffsets(line) { offset, index, _, _ in
            guard let start = clusterStart[index] else { return }
            let x = CGFloat(offset)
            let edges = clusters[start] ?? x...x
            clusters[start] = min(edges.lowerBound, x)...max(edges.upperBound, x)
        }
        var extents: [Range<CGFloat>] = []
        for edges in clusters.values.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard edges.lowerBound < edges.upperBound else { continue }
            if let last = extents.last, edges.lowerBound <= last.upperBound + joiningGap {
                let end = max(last.upperBound, edges.upperBound)
                extents[extents.count - 1] = last.lowerBound..<end
            } else {
                extents.append(edges.lowerBound..<edges.upperBound)
            }
        }
        return extents
    }

    /// Neighbouring clusters' edges may differ by rounding; no real gap is this narrow.
    private static let joiningGap: CGFloat = 0.01
}
