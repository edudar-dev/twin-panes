import Foundation
import Testing

@testable import TextEditKit

struct MarkdownHTMLTests {
    @Test func blocksCarryStableIDsDataLineAndEscaping() {
        let source = """
            # Title & 1 < 2

            Paragraph with **bold**, *italic*, `code <tag>`, and \\"quotes\\".
            """
        let result = MarkdownHTML.render(source)
        #expect(!result.exceededNestingLimit)
        #expect(!result.hasRelativeImages)
        #expect(result.blocks.count == 2)
        #expect(result.blocks[0].id == "b0")
        #expect(result.blocks[0].startLine == 1)
        #expect(result.blocks[0].html.contains("data-line=\"1\""))
        #expect(
            result.blocks[0].html.contains("<h1 id=\"title--1--2\">Title &amp; 1 &lt; 2</h1>"))
        #expect(result.blocks[1].id == "b1")
        #expect(result.blocks[1].startLine == 3)
        #expect(result.blocks[1].html.contains("&lt;tag&gt;"))
        #expect(result.blocks[1].html.contains("&quot;quotes&quot;"))
    }

    @Test func gfmConstructsRenderTablesTaskListsStrikethroughAndAutolinks() {
        let source = """
            - [x] Done item
            - [ ] Open item

            ~~old~~ https://example.com/path

            | Left | Center | Right |
            | :--- | :---: | ---: |
            | a | b | c |
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("<input type=\"checkbox\" disabled checked>"))
        #expect(html.contains("<input type=\"checkbox\" disabled>"))
        #expect(html.contains("<del>old</del>"))
        #expect(html.contains("href=\"https://example.com/path\""))
        #expect(html.contains("title=\"https://example.com/path\""))
        #expect(html.contains("<th class=\"tp-align-left\">Left</th>"))
        #expect(html.contains("<th class=\"tp-align-center\">Center</th>"))
        #expect(html.contains("<th class=\"tp-align-right\">Right</th>"))
        #expect(!html.contains("style="))
    }

    @Test func duplicateHeadingSlugsDeduplicateLikeGitHub() {
        let source = """
            ## Setup Guide
            ## Setup Guide
            ## Setup Guide
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("<h2 id=\"setup-guide\">"))
        #expect(html.contains("<h2 id=\"setup-guide-1\">"))
        #expect(html.contains("<h2 id=\"setup-guide-2\">"))
    }

    @Test func fencedCodeBlocksEscapeContentAndCarryLanguageClass() {
        let source = """
            ```swift
            let x = "<script>alert(1)</script>"
            ```
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("<pre><code class=\"language-swift\">"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(!html.contains("<script>"))
    }

    @Test func rawHTMLBlocksAndInlinesAreOmitted() {
        let source = """
            <div onclick="alert(1)">raw block</div>

            Before <script>evil()</script> <b>bold</b> after.
            """
        let result = MarkdownHTML.render(source)
        let html = result.bodyHTML
        #expect(!html.contains("<script>"))
        #expect(!html.contains("onclick"))
        #expect(!html.contains("raw block"))
        #expect(!html.contains("<b>"))
        #expect(html.contains("Before evil() bold after."))
    }

    @Test func imagesRenderBlockedPlaceholdersForRemoteAndDataURIs() {
        let source = """
            ![Remote](https://cdn.example.com/a.png)
            ![Inline](data:image/png;base64,AAAA)
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("Remote (remote image blocked: cdn.example.com)"))
        #expect(html.contains("Inline (data URI blocked)"))
        #expect(!html.contains("https://cdn.example.com"))
        #expect(!html.contains("data:image/png"))
    }

    @Test func linksRouteAnchorsExternalAndBlockUnsafeSchemes() {
        let source = """
            [Jump](#setup-guide)
            [Docs](https://example.com/docs)
            [Mail](mailto:hi@example.com)
            [JS](javascript:alert(1))
            [File](file:///etc/hosts)
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("<a href=\"#setup-guide\">Jump</a>"))
        #expect(
            html.contains(
                "<a href=\"https://example.com/docs\" title=\"https://example.com/docs\">Docs</a>"))
        #expect(
            html.contains(
                "<a href=\"mailto:hi@example.com\" title=\"mailto:hi@example.com\">Mail</a>"))
        #expect(!html.contains("javascript:"))
        #expect(!html.contains("file:///etc/hosts"))
        #expect(html.contains("<a class=\"tp-md-disabled-link\">JS</a>"))
        #expect(html.contains("<a class=\"tp-md-disabled-link\">File</a>"))
    }

    @Test func deepNestingRendersFallbackNotice() {
        let source = String(repeating: "> ", count: 257) + "*deep*\n"
        let result = MarkdownHTML.render(source)
        #expect(result.exceededNestingLimit)
        #expect(result.blocks.count == 1)
        #expect(result.blocks[0].html.contains(MarkdownHTML.deepNestingMessage))
    }

    @Test func bundledStylesheetResourceExists() {
        let url = Bundle.module.url(forResource: "markdown-preview", withExtension: "css")
        #expect(url != nil)
    }

    @Test func fullPageHTMLIncludesHardenedCSPAndStylesheet() {
        let page = MarkdownHTML.fullPageHTML(bodyHTML: "<div id=\"b0\"><p>Hi</p></div>")
        #expect(page.contains(MarkdownHTML.contentSecurityPolicy))
        #expect(page.contains("href=\"tp-md://style/preview.css\""))
        #expect(page.contains("<main id=\"content\">"))
    }
}
