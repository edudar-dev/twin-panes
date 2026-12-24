// The concept page's files and how the mock reads them.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { GUIDE, openingName } from "./public/concept/disk.js";
import { bytesOf, formatOf, renderMarkdown } from "./public/concept/files.js";
import { markdownPreview, recording } from "./public/formats.js";

test("Quick View lays out the structured formats, whatever the case of the extension", () => {
  const names = ["a.json", "b.CSV", "c.tsv", "d.yaml", "e.yml", "f.xml"];
  assert.deepEqual(names.map(formatOf), ["json", "csv", "tsv", "yaml", "yaml", "xml"]);
  for (const name of ["README.md", "Tape.wav", "json", "a.constructor"]) assert.equal(formatOf(name), undefined, name);
});

test("a file's bytes are its own, or its text as UTF-8", () => {
  const tape = recording();
  assert.ok(bytesOf({ bytes: tape }) === tape, "no copy is made");
  assert.deepEqual([...bytesOf({ content: "é" })], [0xc3, 0xa9]);
});

test("the mock's Markdown has real headings and links only to web addresses", () => {
  const html = renderMarkdown("# Title\n\n[site](https://example.com/?a=1&b=\"2) [bad](javascript:alert) <img>");
  assert.match(html, /<h1>Title<\/h1>/);
  assert.match(html, /<a href="https:\/\/example\.com\/\?a=1&#38;b=&#34;2">site<\/a>/);
  assert.match(html, /<u>bad<\/u> &#60;img&#62;/);
  assert.doesNotMatch(html, /javascript:|<img/);
});

test("the current site's Markdown preview keeps its own heading and link tags", () => {
  assert.equal(markdownPreview("# A [b](https://example.com)"), '<div class="h1">A <u>b</u></div>');
});

test("opening a folder selects its guide, wherever it sorts", () => {
  assert.equal(openingName([{ name: "a.txt" }, { name: GUIDE }]), GUIDE);
  assert.equal(openingName([{ name: "docs", type: "dir" }, { name: "README.md" }]), "README.md");
  assert.equal(openingName([{ name: GUIDE, type: "dir" }, { name: "b.txt" }]), GUIDE, "no guide: the first item");
  assert.equal(openingName([{ name: "a.txt" }, { name: "b.txt" }]), "a.txt");
  assert.equal(openingName([]), undefined);
});
