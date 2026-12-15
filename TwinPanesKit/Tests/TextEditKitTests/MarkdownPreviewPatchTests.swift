import Foundation
import Testing

@testable import TextEditKit

struct MarkdownPreviewPatchTests {
    @Test func identicalBlocksProduceNoPatch() {
        let blocks = [
            MarkdownHTML.Block(id: "b0", startLine: 1, html: "<div id=\"b0\"><p>One</p></div>"),
            MarkdownHTML.Block(id: "b1", startLine: 3, html: "<div id=\"b1\"><p>Two</p></div>"),
        ]
        #expect(MarkdownPreviewPatch.plan(from: blocks, to: blocks) == .none)
    }

    @Test func singleChangedBlockProducesTargetedPatch() {
        let old = [
            MarkdownHTML.Block(id: "b0", startLine: 1, html: "<div id=\"b0\"><p>One</p></div>"),
            MarkdownHTML.Block(id: "b1", startLine: 3, html: "<div id=\"b1\"><p>Two</p></div>"),
        ]
        let new = [
            old[0],
            MarkdownHTML.Block(id: "b1", startLine: 3, html: "<div id=\"b1\"><p>Edited</p></div>"),
        ]
        #expect(
            MarkdownPreviewPatch.plan(from: old, to: new)
                == .patchBlocks([(id: "b1", html: "<div id=\"b1\"><p>Edited</p></div>")]))
    }

    @Test func structuralBlockChangeFallsBackToReplaceAll() {
        let old = [
            MarkdownHTML.Block(id: "b0", startLine: 1, html: "<div id=\"b0\"><p>One</p></div>")
        ]
        let new = [
            old[0],
            MarkdownHTML.Block(id: "b1", startLine: 3, html: "<div id=\"b1\"><p>Two</p></div>"),
        ]
        #expect(
            MarkdownPreviewPatch.plan(from: old, to: new)
                == .replaceAll(new.map(\.html).joined(separator: "\n")))
    }

    @Test func scrollTargetInterpolatesBetweenBlocks() {
        let blocks = [
            MarkdownHTML.Block(id: "b0", startLine: 1, html: ""),
            MarkdownHTML.Block(id: "b1", startLine: 5, html: ""),
            MarkdownHTML.Block(id: "b2", startLine: 15, html: ""),
        ]
        let mid = MarkdownPreviewPatch.scrollTarget(forLine: 10, in: blocks)
        #expect(mid?.id == "b1")
        #expect(mid?.nextID == "b2")
        #expect(mid?.fraction == 0.5)
    }
}
