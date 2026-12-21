import AppKit
import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

@Suite struct SyntaxTokenShiftTests {
    private func token(_ start: Int, _ length: Int, _ kind: SyntaxTokenKind = .key) -> SyntaxToken {
        SyntaxToken(range: NSRange(location: start, length: length), kind: kind)
    }

    @Test func insertionShiftsLaterTokensAndKeepsEarlierTokens() {
        let tokens = [token(0, 4, .key), token(6, 5, .string)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 5, length: 0), changeInLength: 3)
        #expect(shifted == [token(0, 4, .key), token(9, 5, .string)])
    }

    @Test func deletionShiftsLaterTokensLeft() {
        let tokens = [token(0, 4, .key), token(10, 5, .string)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 5, length: 3), changeInLength: -3)
        #expect(shifted == [token(0, 4, .key), token(7, 5, .string)])
    }

    @Test func interiorInsertionStretchesEnclosingTokenAndShiftsFollowing() {
        let tokens = [token(0, 7, .header), token(9, 4, .string)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 2, length: 0), changeInLength: 7)
        #expect(shifted == [token(0, 14, .header), token(16, 4, .string)])
    }

    @Test func rightEdgeDeletionShrinksToken() {
        let tokens = [token(0, 7, .header), token(9, 4, .string)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 6, length: 1), changeInLength: -1)
        #expect(shifted == [token(0, 6, .header), token(8, 4, .string)])
    }

    @Test func editCrossingTokenStartDropsOnlyAffectedTokens() {
        let tokens = [token(0, 4, .key), token(6, 5, .string), token(13, 3, .number)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 5, length: 3), changeInLength: -3)
        #expect(shifted == [token(0, 4, .key), token(10, 3, .number)])
    }

    @Test func insertionAtTokenStartShiftsTokenRight() {
        let tokens = [token(5, 4, .string)]
        let shifted = SyntaxHighlighter.shift(
            tokens, editedRange: NSRange(location: 5, length: 0), changeInLength: 2)
        #expect(shifted == [token(7, 4, .string)])
    }
}

@MainActor
@Suite struct SyntaxHighlighterViewTests {
    @Test func structuredJSONHighlightsViewportWithoutMutatingStorage() async throws {
        let source = "{\"key\": \"value\", \"count\": 42}\n"
        let fixture = try await WindowFixture(utf8(source))
        fixture.controller.setSyntaxHighlightMode(.structured(.json))
        await fixture.controller.finishSyntaxHighlighting()

        let colored = try coloredUnits(in: fixture.textView)
        let keyRange = (source as NSString).range(of: "\"key\"")
        let numRange = (source as NSString).range(of: "42")
        #expect(colored.contains(integersIn: keyRange.location..<NSMaxRange(keyRange)))
        #expect(colored.contains(integersIn: numRange.location..<NSMaxRange(numRange)))
        #expect(
            fixture.textView.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil)
                as? NSColor == .textColor)
    }

    @Test func typingKeepsShiftedTokensColoredWhileDebounceIsPending() async throws {
        let source = "# Notes\n\nBody `code`.\n"
        let fixture = try await WindowFixture(utf8(source))
        let (pauseStarted, pauseEvents) = AsyncStream<Void>.makeStream()
        let releasePause = DispatchSemaphore(value: 0)
        fixture.controller.syntaxTypingPause = { _ in
            pauseEvents.yield(())
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    releasePause.wait()
                    continuation.resume()
                }
            }
        }
        fixture.controller.setSyntaxHighlightMode(.markdown)
        await fixture.controller.finishSyntaxHighlighting()

        fixture.controller.canEdit = true
        fixture.controller.onEdit = { _ in true }
        let view = fixture.textView
        view.insertText("Edited ", replacementRange: NSRange(location: 2, length: 0))

        var started = pauseStarted.makeAsyncIterator()
        await started.next()

        // While the debounced re-tokenize is still paused, both the stretched heading and
        // the shifted inline code token must remain colored.
        let duringPause = try coloredUnits(in: view)
        let headingRange = (view.string as NSString).range(of: "# Edited Notes")
        let codeRange = (view.string as NSString).range(of: "`code`")
        #expect(duringPause.contains(integersIn: headingRange.location..<NSMaxRange(headingRange)))
        #expect(duringPause.contains(integersIn: codeRange.location..<NSMaxRange(codeRange)))

        releasePause.signal()
        await fixture.controller.finishSyntaxHighlighting()

        let afterParse = try coloredUnits(in: view)
        #expect(afterParse.contains(integersIn: headingRange.location..<NSMaxRange(headingRange)))
        #expect(afterParse.contains(integersIn: codeRange.location..<NSMaxRange(codeRange)))
    }

    @Test func staleParseIsDroppedOnRevisionMismatchAfterShift() async throws {
        let initial = "{\"a\": 1}\n"
        let updated = "{\"a\": true}\n"
        let fixture = try await WindowFixture(utf8(initial))
        let gate = DispatchSemaphore(value: 0)
        let (started, events) = AsyncStream<Void>.makeStream()
        let highlighter = SyntaxHighlighter(textView: fixture.textView) { source in
            if source == initial {
                events.yield(())
                events.finish()
                gate.wait()
            }
            return StructuredTokenizer.tokenize(source, format: .json)
        }
        highlighter.highlightNow()
        var iterator = started.makeAsyncIterator()
        await iterator.next()

        highlighter.shiftTokens(editedRange: NSRange(location: 6, length: 1), changeInLength: 3)
        fixture.textView.string = updated
        highlighter.highlightNow()
        gate.signal()
        await highlighter.finish()

        let colored = try coloredUnits(in: fixture.textView)
        let keyword = (updated as NSString).range(of: "true")
        #expect(colored.contains(integersIn: keyword.location..<NSMaxRange(keyword)))
    }

    @Test func switchingStructuredModesReplacesColorsCleanly() async throws {
        let source = "key: 123\n"
        let fixture = try await WindowFixture(utf8(source))
        fixture.controller.setSyntaxHighlightMode(.structured(.yaml))
        await fixture.controller.finishSyntaxHighlighting()
        let yamlColored = try coloredUnits(in: fixture.textView)
        #expect(!yamlColored.isEmpty)

        fixture.controller.setSyntaxHighlightMode(nil)
        let cleared = try coloredUnits(in: fixture.textView)
        #expect(cleared.isEmpty)
    }

    private func coloredUnits(in view: NSTextView) throws -> IndexSet {
        let rect = view.visibleRect
        if let image = view.bitmapImageRepForCachingDisplay(in: rect) {
            view.cacheDisplay(in: rect, to: image)
        }
        let layout = try #require(view.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let viewport = try #require(layout.textViewportLayoutController.viewportRange)
        var colored = IndexSet()
        layout.enumerateRenderingAttributes(from: viewport.location, reverse: false) {
            _, attributes, range in
            if attributes[.foregroundColor] != nil {
                let start = content.offset(from: layout.documentRange.location, to: range.location)
                let end = content.offset(from: layout.documentRange.location, to: range.endLocation)
                colored.insert(integersIn: start..<end)
            }
            return true
        }
        return colored
    }
}
