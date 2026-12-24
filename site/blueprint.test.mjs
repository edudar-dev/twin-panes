// What the concept's X-ray says and where it says it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { BANNER_FACTS, windowFacts } from "./public/concept/facts.js";
import { PARTS } from "./public/concept/parts.js";

test("the window's facts name its size, size class and pixel density", () => {
  assert.equal(windowFacts(390, 844, 3), "390 × 844 · phone · 3×");
  assert.equal(windowFacts(1440, 900, 2), "1440 × 900 · laptop · 2×");
  assert.equal(windowFacts(1234, 700, 1.3333333), "1234 × 700 · tablet · 1.33×");
});

test("the size classes change where the page's layout does", () => {
  const classOf = width => windowFacts(width, 800, 1).split(" · ")[1];
  const boundaries = { 779: "phone", 780: "tablet", 1279: "tablet", 1280: "laptop", 2079: "laptop", 2080: "ultra-wide" };
  for (const [width, name] of Object.entries(boundaries)) assert.equal(classOf(Number(width)), name, width);
});

/** A lossy WebP's pixel size: 14 bits each, after the VP8 chunk's frame tag and start code. */
function webpSize(bytes) {
  assert.equal(bytes.toString("ascii", 0, 4) + bytes.toString("ascii", 8, 16), "RIFFWEBPVP8 ");
  const [WIDTH_AT, HEIGHT_AT, SIZE_BITS] = [26, 28, 0x3fff];
  return [WIDTH_AT, HEIGHT_AT].map(at => bytes.readUInt16LE(at) & SIZE_BITS);
}

test("the banner's facts are its file's real format and size", () => {
  const [width, height] = webpSize(readFileSync(new URL("./public/hero.webp", import.meta.url)));
  assert.equal(BANNER_FACTS, `hero.webp · WebP · ${width} × ${height}`);
});

const repository = path => new URL("../" + path, import.meta.url);
const commands = readFileSync(repository("TwinPanes/Commands.swift"), "utf8");
const moduleSources = module => {
  const folder = `TwinPanesKit/Sources/${module}/`;
  if (!existsSync(repository(folder))) return "";
  return readdirSync(repository(folder), { recursive: true }).filter(file => file.endsWith(".swift"))
    .map(file => readFileSync(repository(folder + file), "utf8")).join("\n");
};

/** Whether the app still has what a tag names: a class in its module, a command or a script. */
function inTheApp(name) {
  if (name.startsWith("scripts/")) return existsSync(repository(name));
  const [owner, type] = name.split(".");
  if (/^[a-z]/.test(owner)) return commands.includes(`CommandID = "${name}"`);
  return new RegExp(`^[\\w@ ]*\\b(class|struct|enum|actor) ${type}\\b`, "m").test(moduleSources(owner));
}

test("the check for names knows what the app has from what it hasn't", () => {
  for (const name of ["BrowserKit.FileListTableView", "browser.view", "scripts/install-local.sh"]) assert.ok(inTheApp(name), name);
  for (const name of ["BrowserKit.HexView", "NoKit.HexView", "browser.zip", "scripts/release.sh", "TextEditKit.MarkdownView"]) {
    assert.ok(!inTheApp(name), name);
  }
});

test("every class, module, command and script named in X-ray is in the app", () => {
  for (const { id, name, says } of PARTS) {
    assert.ok(inTheApp(name), `${id}: ${name}`);
    assert.doesNotMatch(says, /\b[A-Z][a-z]+[A-Z]\w*|\b[A-Z]{3,}[a-z]\w*/, `${id} names a class outside its name`);
  }
  assert.equal(new Set(PARTS.map(part => part.id)).size, PARTS.length, "ids are unique");
});

test("each part of the window that X-ray shows is tagged", () => {
  const tagged = PARTS.map(part => part.on).join(" ");
  const window = [
    ".segmented", "#left-breadcrumbs", "#left-pane thead", "#left-tbody", "#left-pane .pane-footer",
    ".divider-pill", ".md-view", ".code-viewer", ".card", "#right-tbody", ".editor-gutter", ".editor-textarea",
    ".editor-live-preview", ".hex-off", ".hex-bytes", ".hex-ascii", ".inspector",
    "#fk-f2", "#fk-f3", "#fk-f4", "#fk-f5", "#fk-f6", "#fk-f7", "#fk-f8", "#btn-copy-build",
    "#conflict-modal .modal-sheet", "#prompt-modal .modal-sheet",
  ];
  for (const selector of window) assert.ok(tagged.includes(selector), selector);
});
