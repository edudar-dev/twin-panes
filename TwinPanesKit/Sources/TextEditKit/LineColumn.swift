import Foundation

/// Why Go to Line couldn't read what was typed.
public enum LineColumnError: Error, Equatable, Sendable {
    /// Not a number, or a `line:column` with a part missing.
    case notANumber
    /// Zero or negative; lines and columns count from 1.
    case notPositive

    public var message: String {
        switch self {
        case .notANumber: "Type a line (42) or a line and column (42:7)"
        case .notPositive: "Lines and columns count from 1"
        }
    }
}

/// A place in the text that Go to Line (docs/spec/editors.md#editable-text-mode) was asked for: a line and
/// a column, both counted from 1, the column in characters (grapheme clusters).
public struct LineColumn: Equatable, Sendable {
    /// Counting a column walks the line from its start, so no more than this many UTF-16
    /// units of it are walked (docs/spec/README.md#system-constraints: no main-thread work scaling with the file).
    public static let scanLimit = 100_000

    public let line: Int
    public let column: Int

    public init(line: Int, column: Int = 1) {
        self.line = line
        self.column = column
    }

    /// Reads `line` or `line:column`, with white space around the parts allowed. A
    /// number too big for `Int` reads as the biggest one, which `offset` clamps like any
    /// other number past the end.
    public static func parse(_ input: String) -> Result<LineColumn, LineColumnError> {
        let parts = input.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return .failure(.notANumber) }
        var numbers: [Int] = []
        for part in parts {
            switch number(part) {
            case .success(let value): numbers.append(value)
            case .failure(let error): return .failure(error)
            }
        }
        return .success(LineColumn(line: numbers[0], column: numbers.count > 1 ? numbers[1] : 1))
    }

    private static func number(_ part: Substring) -> Result<Int, LineColumnError> {
        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNegative = trimmed.hasPrefix("-")
        let digits = isNegative ? trimmed.dropFirst() : trimmed[...]
        guard !digits.isEmpty,
            digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) })
        else { return .failure(.notANumber) }
        let value = Int(digits) ?? .max
        return isNegative || value == 0 ? .failure(.notPositive) : .success(value)
    }

    /// The UTF-16 offset of this place in `text`, which `lineStarts` indexes. A line past
    /// the end is the last line, and a column past the end of its line is the end of the
    /// line, before its line ending. A line longer than `scanLimit` units stops there.
    public func offset(in text: NSString, lineStarts: LineStarts) -> Int {
        let lineIndex = min(line, lineStarts.lineCount) - 1
        let start = lineStarts.lineStart(of: lineIndex) ?? 0
        let end = Self.contentEnd(ofLine: lineIndex, in: text, lineStarts: lineStarts)
        let limit = min(end, start + Self.scanLimit)
        var position = start
        for _ in 1..<max(column, 1) where position < limit {
            position = min(NSMaxRange(text.rangeOfComposedCharacterSequence(at: position)), end)
        }
        return position
    }

    /// Where line `lineIndex` ends, before its line ending.
    private static func contentEnd(
        ofLine lineIndex: Int, in text: NSString, lineStarts: LineStarts
    ) -> Int {
        guard let nextStart = lineStarts.lineStart(of: lineIndex + 1) else { return text.length }
        let start = lineStarts.lineStart(of: lineIndex) ?? 0
        let isCarriageReturnLineFeed =
            nextStart - start >= 2 && text.character(at: nextStart - 2) == 0x0D
            && text.character(at: nextStart - 1) == 0x0A
        return nextStart - (isCarriageReturnLineFeed ? 2 : 1)
    }
}
