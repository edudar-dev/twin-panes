// The concept page's files and how the mock reads them.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { GUIDE, HOME, makeDisk, openingName } from "./public/concept/disk.js";
import { bytesOf, formatOf, renderMarkdown } from "./public/concept/files.js";
import { markdownPreview, PRETTY, recording } from "./public/formats.js";
import { GUEST_LEDGER_CSV, HOUSEKEEPING_YAML, KEY_CABINET_XML, ROOM_SERVICE_JSON } from "./public/sample-files.js";

const FOLDERS = ["File work", "Quick View", "Editing", "Hex", "Themes and settings", "Under the hood", "Install", "What's next"];
const topLevel = () => makeDisk()[HOME];
const folder = name => topLevel().find(item => item.name === name).children;

test("Quick View lays out the structured formats, whatever the case of the extension", () => {
  const names = ["a.json", "b.CSV", "c.tsv", "d.yaml", "e.yml", "f.xml"];
  assert.deepEqual(names.map(formatOf), ["json", "csv", "tsv", "yaml", "yaml", "xml"]);
  assert.equal(formatOf("TwinPanes.entitlements"), "xml", "a property list");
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

test("the top level is the README, then a folder for each feature", () => {
  assert.deepEqual(topLevel().map(item => item.name), ["README.md", ...FOLDERS]);
});

test("each folder has a guide with a try-it step, and something else to open", () => {
  for (const name of FOLDERS) {
    const guide = folder(name).find(item => item.name === GUIDE);
    assert.match(guide?.content ?? "", /^# .+/, name);
    assert.match(guide.content, /^## Try it$/m, name);
    assert.ok(folder(name).length > 1, name);
  }
});

test("every file a guide names is in its folder", () => {
  const named = /`([^`]+\.(?:app|csv|entitlements|json|log|md|swift|txt|wav|xml|yaml))`/g;
  for (const name of FOLDERS) {
    const names = folder(name).map(item => item.name);
    for (const [, file] of folder(name)[0].content.matchAll(named)) assert.ok(names.includes(file), `${name}: ${file}`);
  }
});

test("opening a folder selects its guide, wherever it sorts", () => {
  for (const name of FOLDERS) assert.equal(openingName(folder(name).toReversed()), GUIDE, name);
  assert.equal(openingName(topLevel()), "README.md");
  assert.equal(openingName([{ name: "a.txt" }, { name: GUIDE }]), GUIDE);
  assert.equal(openingName([{ name: "docs", type: "dir" }, { name: "README.md" }]), "README.md");
  assert.equal(openingName([{ name: GUIDE, type: "dir" }, { name: "b.txt" }]), GUIDE, "no guide: the first item");
  assert.equal(openingName([{ name: "a.txt" }, { name: "b.txt" }]), "a.txt");
  assert.equal(openingName([]), undefined);
});

test("Quick View's samples are the current site's, and are laid out and colored", () => {
  const samples = Object.fromEntries(folder("Quick View").slice(1).map(file => [formatOf(file.name), file.content]));
  assert.deepEqual(samples, { csv: GUEST_LEDGER_CSV, yaml: HOUSEKEEPING_YAML, xml: KEY_CABINET_XML, json: ROOM_SERVICE_JSON });
  // XML takes a browser's parser.
  for (const format of ["json", "csv", "yaml"]) assert.match(PRETTY[format](samples[format]), /<i class="/, format);
});

test("the recording is a real WAV file", () => {
  const tape = folder("Hex").find(item => item.name.endsWith(".wav"));
  const text = (from, to) => String.fromCharCode(...bytesOf(tape).subarray(from, to));
  assert.deepEqual([text(0, 4), text(8, 16), text(36, 40)], ["RIFF", "WAVEfmt ", "data"]);
  assert.equal(new DataView(bytesOf(tape).buffer).getUint32(0x18, true), 44100);
});

test("a UTF-16 file has a byte order mark and two bytes a character", () => {
  assert.deepEqual([...bytesOf({ content: "Aé", encoding: "UTF-16 LE" })], [0xff, 0xfe, 0x41, 0, 0xe9, 0]);
});

const appSource = path => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

test("Under the hood shows the app's own entitlements and code", () => {
  const shown = name => folder("Under the hood").find(file => file.name === name).content;
  assert.equal(shown("TwinPanes.entitlements"), appSource("Config/TwinPanes.entitlements"));
  const excerpts = {
    "LargeTextLimits.swift": "TwinPanesCore/LargeTextLimits.swift",
    "VirtualTextView.swift": "TextEditKit/VirtualTextView.swift",
    "FunctionKeyBar.swift": "WorkspaceKit/UI/FunctionKeyBar.swift",
  };
  for (const [name, path] of Object.entries(excerpts)) {
    const source = appSource(`TwinPanesKit/Sources/${path}`);
    for (const line of shown(name).split("\n").filter(line => !line.trim().startsWith("//"))) assert.ok(source.includes(line), `${name}: ${line}`);
  }
});

// A parser's tree, as far as the XML layout reads it.
const element = (tagName, ...childNodes) => ({
  nodeType: 1, tagName, attributes: [], childNodes, children: childNodes.filter(node => node.nodeType === 1),
  textContent: childNodes.filter(node => node.nodeType !== 8).map(node => node.textContent).join(""),
});
const comment = data => ({ nodeType: 8, data, textContent: data });
const chars = textContent => ({ nodeType: 3, textContent });

test("laid out XML keeps its comments and whatever stands before the root", () => {
  const root = element("plist", chars("\n  "), comment(" why "), element("key", chars("a")), element("true"));
  globalThis.DOMParser = class {
    parseFromString() { return { documentElement: root, querySelector: () => null }; }
  };
  try {
    const shown = PRETTY.xml("<!DOCTYPE plist>\n<plist/>").replace(/<\/?i[^>]*>/g, "");
    assert.equal(shown, "&#60;!DOCTYPE plist&#62;\n&lt;plist&gt;\n  &#60;!-- why --&#62;\n  &lt;key&gt;a&lt;/key&gt;\n  &lt;true/&gt;\n&lt;/plist&gt;");
  } finally {
    delete globalThis.DOMParser;
  }
});
