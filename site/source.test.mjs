// A Markdown page's source and bytes, as X-ray shows them in place of the page.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { HOME, makeDisk } from "./public/concept/disk.js";
import { renderMarkdown } from "./public/concept/files.js";
import { blocksOf, bytesHtml, sourceHtml } from "./public/concept/source.js";
import { TRAIL } from "./public/formats.js";

/** Lines that look like a list, but aren't one to the preview, and some that are. */
const NEAR_LISTS = ["text\n1) one\nmore", "-\n-\ttab\nmore", "- \n1. ", "1.\n+ plus\n  - in"];
const TEXTS = [TRAIL, "", "Just a line.", ...NEAR_LISTS, "# Title\nand on\n- one\n- two\n> said\n---\n```\nopen", ...makeDisk()[HOME]
  .flatMap(item => item.children ?? [item]).filter(file => file.name.endsWith(".md")).map(file => file.content)];

/** The elements of a rendered page, each by its tag: the renderer writes one to a line. */
const elementsOf = text => renderMarkdown(text).replace(/<pre\b[^>]*>[\s\S]*?<\/pre>/g, "<pre>").split("\n").filter(Boolean)
  .map(line => line.match(/^<(\w+)/)[1]);
const TAGS = { heading: /^h[1-6]$/, code: /^pre$/, rule: /^hr$/, quote: /^blockquote$/, table: /^table$/, list: /^[ou]l$/, text: /^p$/ };

test("a page's source is cut into one block for each element it renders", () => {
  for (const text of TEXTS) {
    const blocks = blocksOf(text), elements = elementsOf(text);
    assert.equal(blocks.length, elements.length, text.slice(0, 40));
    blocks.forEach(({ kind }, i) => assert.match(elements[i], TAGS[kind], text.slice(0, 40)));
  }
});

test("a block's offset is where its bytes are in the file", () => {
  const encoder = new TextEncoder(), decoder = new TextDecoder();
  for (const text of TEXTS) {
    const bytes = encoder.encode(text);
    for (const block of blocksOf(text)) {
      const own = encoder.encode(block.text).length;
      assert.equal(decoder.decode(bytes.subarray(block.offset, block.offset + own)), block.text);
    }
  }
});

const plain = html => html.replace(/<[^>]+>/g, "").replace(/&#(\d+);/g, (_, code) => String.fromCharCode(code));

test("the source reads as it is written, with nothing of it taken for markup", () => {
  for (const text of TEXTS) for (const block of blocksOf(text)) assert.equal(plain(sourceHtml(block)), block.text);
  assert.equal(sourceHtml({ kind: "text", text: "<b>&" }), "&#60;b&#62;&#38;");
});

test("Markdown's own signs are marked, and code has only its fences marked", () => {
  assert.equal(sourceHtml({ kind: "heading", text: "## Hex" }), "<u>## </u>Hex");
  assert.equal(sourceHtml({ kind: "text", text: "a **b** `c`" }), "a <u>**</u>b<u>**</u> <u>`</u>c<u>`</u>");
  assert.equal(sourceHtml({ kind: "text", text: "[Open](Hex/)" }), "<u>[</u><a href=\"#\">Open</a><u>](Hex/)</u>");
  assert.equal(sourceHtml({ kind: "code", text: "```\n# a `b`\n```" }), "<u>```</u>\n# a `b`\n<u>```</u>");
});

test("a link quoted in code is no link, as on the page", () => {
  const text = "`[a](b)` and [c](d)";
  assert.equal(sourceHtml({ kind: "text", text }).match(/<a /g).length, renderMarkdown(text).match(/<a /g).length);
  assert.match(sourceHtml({ kind: "text", text }), /^<u>`<\/u>\[a\]\(b\)<u>`<\/u> and /);
});

test("bytes are in hex, with blanks and signs set apart from letters and digits", () => {
  assert.equal(bytesHtml(new TextEncoder().encode("A 1\n*é")), "41 <s>20</s> 31 <s>0a</s> <u>2a</u> <u>c3</u> <u>a9</u>");
});

test("the source links what the page links, and nothing else", () => {
  const texts = [
    "*[one](one.md)* [two](two.md)", "~~[one](one.md)~~ [two](two.md)", "[one](mailto:a) [two](two.md)",
    "- a * b\n- [two](two.md) c * d", "| a | b |\n|---|---|\n| *x | [two](two.md) y* |"
  ];
  for (const text of texts) {
    const [block] = blocksOf(text);
    const labels = [...sourceHtml(block).matchAll(/<a [^>]*>([^<]*)<\/a>/g)].map(([, label]) => label);
    assert.deepEqual(labels, ["two"], text);
    assert.equal(renderMarkdown(text).match(/<a /g).length, 1, text);
    assert.equal(plain(sourceHtml(block)), text);
  }
});
