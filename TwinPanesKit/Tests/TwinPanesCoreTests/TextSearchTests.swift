import Foundation
import Testing

@testable import TwinPanesCore

struct TextSearchTests {
    func ranges(
        _ pattern: String, in text: String, _ options: TextSearch.Options = .init()
    ) throws -> [Range<Int>] {
        try TextSearch(pattern, options: options).all(in: text).ranges
    }

    /// Applies Replace All's replacements, back to front.
    func replacingAll(
        _ pattern: String, in text: String, with template: String,
        _ options: TextSearch.Options = .init()
    ) throws -> String {
        let result = NSMutableString(string: text)
        let search = try TextSearch(pattern, options: options)
        for replacement in try search.replacements(in: text, template: template).reversed() {
            result.replaceCharacters(in: NSRange(replacement.range), with: replacement.text)
        }
        return result as String
    }

    @Test func aLiteralPatternIgnoresRegexSyntax() throws {
        #expect(try ranges("a.b", in: "a.b axb a.b") == [0..<3, 8..<11])
    }

    @Test func ignoreCaseMatchesEveryCase() throws {
        #expect(try ranges("foo", in: "Foo foo FOO") == [4..<7])
        #expect(try ranges("foo", in: "Foo foo FOO", .init(ignoresCase: true)).count == 3)
    }

    @Test func wholeWordSkipsMatchesInsideWords() throws {
        let options = TextSearch.Options(matchesWholeWords: true)
        #expect(try ranges("cat", in: "cat concat cat_ cat.", options) == [0..<3, 16..<19])
    }

    @Test func aRegularExpressionMatchesItsSyntax() throws {
        let options = TextSearch.Options(isRegularExpression: true)
        #expect(try ranges("\\d+", in: "a1 b22 c333", options) == [1..<2, 4..<6, 8..<11])
    }

    @Test func rangesCountUTF16Units() throws {
        #expect(try ranges("x", in: "é😀x") == [3..<4])
    }

    @Test func findAllIsCappedAtTheLimit() throws {
        let search = try TextSearch("a", options: .init())
        #expect(
            try search.all(in: "aaaa", limit: 2)
                == .init(ranges: [0..<1, 1..<2], isTruncated: true))
        #expect(try search.all(in: "aaaa", limit: 4).isTruncated == false)
    }

    @Test func nextWrapsInBothDirections() throws {
        let search = try TextSearch("ab", options: .init())
        let text = "ab..ab..ab"
        #expect(try search.next(after: 1..<1, in: text, direction: .forward)?.range == 4..<6)
        #expect(
            try search.next(after: 8..<10, in: text, direction: .forward)
                == .init(range: 0..<2, wrapped: true))
        #expect(
            try search.next(after: 8..<10, in: text, direction: .forward, wraps: false) == nil)
        #expect(try search.next(after: 8..<10, in: text, direction: .backward)?.range == 4..<6)
        #expect(
            try search.next(after: 0..<2, in: text, direction: .backward)
                == .init(range: 8..<10, wrapped: true))
    }

    @Test func findNextStepsPastAnEmptyMatchAtTheCursor() throws {
        let search = try TextSearch("^", options: .init(isRegularExpression: true))
        let text = "ab\ncd"
        #expect(try search.next(after: 0..<0, in: text, direction: .forward)?.range == 3..<3)
        #expect(
            try search.next(after: 3..<3, in: text, direction: .forward)
                == .init(range: 0..<0, wrapped: true))
        #expect(try search.next(after: 3..<3, in: text, direction: .backward)?.range == 0..<0)
    }

    /// Replace All replaces what Find All finds, so each empty position must come once.
    @Test func findAllFindsEachEmptyMatchOnce() throws {
        let options = TextSearch.Options(isRegularExpression: true)
        #expect(try ranges("\\b", in: "ab cd", options) == [0..<0, 2..<2, 3..<3, 5..<5])
        // ICU sees no line start after the final line ending.
        #expect(try ranges("^", in: "ab\ncd\n", options) == [0..<0, 3..<3])
    }

    @Test func replaceAllReplacesEachEmptyMatchOnce() throws {
        let regex = TextSearch.Options(isRegularExpression: true)
        #expect(try replacingAll("\\b", in: "ab cd", with: "|", regex) == "|ab| |cd|")
        // ICU sees no line start after the final line ending.
        #expect(try replacingAll("^", in: "ab\ncd\n", with: "> ", regex) == "> ab\n> cd\n")
    }

    @Test func regexReplacementExpandsGroupReferences() throws {
        let regex = TextSearch.Options(isRegularExpression: true)
        let replaced = try replacingAll("(\\w+)@(\\w+)", in: "x a@b y", with: "$2 at $1", regex)
        #expect(replaced == "x b at a y")
    }

    @Test func literalReplacementInsertsTheTemplateAsTyped() throws {
        #expect(try replacingAll("a", in: "a-a", with: "$0\\n") == "$0\\n-$0\\n")
    }

    @Test func replacementOfASelectionNeedsItToBeExactlyAMatch() throws {
        let search = try TextSearch("(a+)b", options: .init(isRegularExpression: true))
        let text = "xaab aab"
        #expect(search.replacement(forMatchAt: 1..<4, in: text, template: "<$1>") == "<aa>")
        #expect(search.replacement(forMatchAt: 2..<4, in: text, template: "<$1>") == "<a>")
        #expect(search.replacement(forMatchAt: 1..<3, in: text, template: "<$1>") == nil)
        #expect(search.replacement(forMatchAt: 0..<4, in: text, template: "<$1>") == nil)
        #expect(search.replacement(forMatchAt: 6..<99, in: text, template: "<$1>") == nil)
    }

    @Test func aCancelledSearchThrows() throws {
        let search = try TextSearch("a", options: .init())
        let token = SearchCancellation()
        token.cancel()
        #expect(throws: CancellationError.self) {
            try search.all(in: "aaa", cancellation: token)
        }
        #expect(throws: CancellationError.self) {
            try search.next(after: 0..<0, in: "aaa", direction: .forward, cancellation: token)
        }
        #expect(throws: CancellationError.self) {
            try search.replacements(in: "aaa", template: "b", cancellation: token)
        }
    }

    @Test func emptyAndInvalidPatternsAreRefused() {
        #expect(throws: TextSearch.PatternError.empty) {
            try TextSearch("", options: .init(isRegularExpression: true))
        }
        #expect {
            try TextSearch("(", options: .init(isRegularExpression: true))
        } throws: { error in
            if case .invalid = error as? TextSearch.PatternError { true } else { false }
        }
        #expect((try? TextSearch("(", options: .init())) != nil)
    }

    @Test func runsOnTheSearchPool() async throws {
        let search = try TextSearch("b", options: .init())
        let text = "abcabc"
        let found = try await Searcher.run { token in
            try search.all(in: text, cancellation: token)
        }
        #expect(found.ranges == [1..<2, 4..<5])
    }
}
