import Foundation
import Testing

@testable import TextEditKit

struct MarkdownHTMLTests {
    @Test func blocksCarryStableIDsDataLineAndEscaping() {
        let result = MarkdownHTML.render(
            "# Title & 1 < 2\n\n"
                + "Paragraph with **bold**, *italic*, `code <tag>`, and \\\"quotes\\\".")
        #expect(!result.exceededNestingLimit && !result.hasRelativeImages)
        #expect(result.blocks.count == 2)
        #expect(result.blocks[0].id == "tp-md-b0" && result.blocks[0].startLine == 1)
        #expect(result.blocks[0].html.contains("data-line=\"1\""))
        #expect(result.blocks[0].html.contains("<h1 id=\"title--1--2\">Title &amp; 1 &lt; 2</h1>"))
        #expect(result.blocks[1].id == "tp-md-b1" && result.blocks[1].startLine == 3)
        #expect(result.blocks[1].html.contains("&lt;tag&gt;"))
        #expect(result.blocks[1].html.contains("&quot;quotes&quot;"))
    }

    @Test func gfmConstructsRenderTablesTaskListsStrikethroughAndAutolinks() {
        let source = """
            - [x] Done item
            - [ ] Open item

            ~~old~~ https://example.com/path

            - [x] First loose

            - [ ] Second loose

            | Left | Center | Right |
            | :--- | :---: | ---: |
            | a | b | c |
            | ^ | XOR | d |
            """
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(
            html.contains(
                "<li class=\"tp-task-item\"><input type=\"checkbox\" disabled checked> Done item"))
        #expect(
            html.contains(
                "<li class=\"tp-task-item\"><input type=\"checkbox\" disabled> Open item"))
        #expect(html.contains("<p><input type=\"checkbox\" disabled checked> First loose</p>"))
        #expect(html.contains("<p><input type=\"checkbox\" disabled> Second loose</p>"))
        #expect(html.contains("<del>old</del>"))
        #expect(html.contains("href=\"https://example.com/path\""))
        #expect(html.contains("title=\"https://example.com/path\""))
        #expect(html.contains("<th class=\"tp-align-left\">Left</th>"))
        #expect(html.contains("<th class=\"tp-align-center\">Center</th>"))
        #expect(html.contains("<th class=\"tp-align-right\">Right</th>"))
        #expect(html.contains("<td class=\"tp-align-left\">^</td>"))
        #expect(!html.contains("style="))
    }

    @Test func headingSlugsDeduplicateAndAvoidCollisions() {
        let setupHTML = MarkdownHTML.render("## Setup Guide\n## Setup Guide\n## Setup Guide")
            .bodyHTML
        #expect(setupHTML.contains("<h2 id=\"setup-guide\">"))
        #expect(setupHTML.contains("<h2 id=\"setup-guide-1\">"))
        #expect(setupHTML.contains("<h2 id=\"setup-guide-2\">"))

        let forwardHTML = MarkdownHTML.render("## Foo\n## Foo\n## Foo 1").bodyHTML
        #expect(forwardHTML.contains("<h2 id=\"foo\">"))
        #expect(forwardHTML.contains("<h2 id=\"foo-1\">"))
        #expect(forwardHTML.contains("<h2 id=\"foo-1-1\">"))

        let reverseHTML = MarkdownHTML.render("## Foo 1\n## Foo\n## Foo").bodyHTML
        #expect(reverseHTML.contains("<h2 id=\"foo-1\">"))
        #expect(reverseHTML.contains("<h2 id=\"foo\">"))
        #expect(reverseHTML.contains("<h2 id=\"foo-2\">"))

        let result = MarkdownHTML.render("# Content\n## B1\n## tp-md-content\n## tp-md-b0")
        #expect(result.blocks[0].id == "tp-md-b0")
        #expect(result.blocks[1].id == "tp-md-b1")
        #expect(result.bodyHTML.contains("<h1 id=\"content\">"))
        #expect(result.bodyHTML.contains("<h2 id=\"b1\">"))
        #expect(result.bodyHTML.contains("<h2 id=\"tp-md-content-1\">"))
        #expect(result.bodyHTML.contains("<h2 id=\"tp-md-b0-1\">"))
    }

    @Test func fencedCodeBlocksEscapeContentAndCarryLanguageClass() {
        let html = MarkdownHTML.render(
            "```swift\nlet x = \"<script>alert(1)</script>\"\n```"
        ).bodyHTML
        #expect(html.contains("<pre><code class=\"language-swift\">"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(!html.contains("<script>"))
    }

    @Test func rawHTMLBlocksAndInlinesAreOmitted() {
        let source =
            "<div onclick=\"alert(1)\">raw block</div>\n\n"
            + "Before <script>evil()</script> <b>bold</b> after."
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(!html.contains("<script>"))
        #expect(!html.contains("onclick"))
        #expect(!html.contains("raw block"))
        #expect(!html.contains("<b>"))
        #expect(html.contains("Before evil() bold after."))
    }

    @Test func imagesRenderBlockedPlaceholdersForRemoteAndDataURIs() {
        let source =
            "![Remote](https://cdn.example.com/a.png)\n"
            + "![Inline](data:image/png;base64,AAAA)"
        let html = MarkdownHTML.render(source).bodyHTML
        #expect(html.contains("Remote (remote image blocked: cdn.example.com)"))
        #expect(html.contains("Inline (data URI blocked)"))
        #expect(!html.contains("https://cdn.example.com"))
        #expect(!html.contains("data:image/png"))
    }

    @Test func linksRouteAnchorsExternalAndBlockUnsafeSchemes() {
        let source =
            "[Jump](#setup-guide) [Docs](https://example.com/docs) "
            + "[Mail](mailto:hi@example.com) [JS](javascript:alert(1)) [File](file:///etc/hosts)"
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

    @Test func relativeLinksDecodeOncePreservingEncodedReservedCharacters() {
        #expect(MarkdownResourcePolicy.classifyLink("a%23b.md") == .relative("a#b.md"))
        #expect(MarkdownResourcePolicy.classifyLink("100%2525.md") == .relative("100%25.md"))
        #expect(MarkdownResourcePolicy.classifyLink("what%3Fnow.md") == .relative("what?now.md"))
        #expect(
            MarkdownResourcePolicy.classifyLink("notes/my%20file.md")
                == .relative("notes/my file.md"))
        #expect(MarkdownResourcePolicy.classifyLink("page.md#intro") == .relative("page.md"))
        #expect(MarkdownResourcePolicy.classifyLink("page.md?x=1#intro") == .relative("page.md"))
        #expect(MarkdownResourcePolicy.classifyLink("%2Fetc/hosts") == .unsupported)
    }

    @Test func deepNestingRendersFallbackNotice() {
        let source = String(repeating: "> ", count: 257) + "*deep*\n"
        let result = MarkdownHTML.render(source)
        #expect(result.exceededNestingLimit)
        #expect(result.blocks.count == 1)
        #expect(result.blocks[0].html.contains(MarkdownHTML.deepNestingMessage))
    }

    @Test func fullPageHTMLIncludesHardenedCSPAndBundledStylesheet() {
        #expect(Bundle.module.url(forResource: "markdown-preview", withExtension: "css") != nil)
        let page = MarkdownHTML.fullPageHTML(bodyHTML: "<div id=\"tp-md-b0\"><p>Hi</p></div>")
        #expect(page.contains(MarkdownHTML.contentSecurityPolicy))
        #expect(page.contains("href=\"tp-md://style/preview.css\""))
        #expect(page.contains("<main id=\"tp-md-content\">"))
    }
}
