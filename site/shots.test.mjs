// Holds the screenshots to the themes: a capture of each view in each theme, Light and Dark,
// and pages that show the one for their theme and appearance.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { landingPage } from "./page.js";
import { makeDisk } from "./public/concept/disk.js";
import { documentHtml } from "./public/concept/document.js";
import { renderMarkdown } from "./public/concept/files.js";
import { README_MD } from "./public/concept/guides.js";
import { shotPicture, showShot, watchShots } from "./public/shots.js";

const VIEWS = ["panels", "quick", "hex"];
const POLARITIES = ["light", "dark"];
const SIZE = { width: 1280, height: 765 };
const SYSTEM_DARK = "(prefers-color-scheme: dark)";
const folder = new URL("./public/shots/", import.meta.url);

/** The page's ids of the app's themes, which are its names but for High Contrast. */
const themes = () => {
  const source = readFileSync(new URL("../TwinPanesKit/Sources/TwinPanesCore/AppTheme.swift", import.meta.url), "utf8");
  const body = source.slice(source.indexOf("enum AppTheme"), source.indexOf("var displayName", source.indexOf("enum AppTheme")));
  return [...body.matchAll(/^ +case (\w+)$/gm)].map(([, id]) => (id === "highContrast" ? "contrast" : id));
};

/** A WebP's size: from the canvas of an extended file, or the frame of a plain lossy one. */
function sizeOf(bytes) {
  const chunk = bytes.toString("latin1", 12, 16);
  if (chunk === "VP8X") return { width: bytes.readUIntLE(24, 3) + 1, height: bytes.readUIntLE(27, 3) + 1 };
  assert.equal(chunk, "VP8 ");
  return { width: bytes.readUInt16LE(26) & 0x3fff, height: bytes.readUInt16LE(28) & 0x3fff };
}

test("there is a capture of each view in each theme, Light and Dark, all one size", () => {
  const expected = VIEWS.flatMap(view => themes().flatMap(theme => POLARITIES.map(p => `${view}-${theme}-${p}.webp`)));
  assert.equal(themes().length, 9);
  assert.deepEqual(readdirSync(folder).sort(), expected.sort());
  for (const name of expected) assert.deepEqual(sizeOf(readFileSync(new URL(name, folder))), SIZE, name);
});

const picture = (view, theme) => new RegExp(
  `<picture data-shot="${view}"><source media="\\(prefers-color-scheme: dark\\)" srcset="/shots/${view}-${theme}-dark\\.webp">` +
  `<img loading="lazy" src="/shots/${view}-${theme}-light\\.webp" width="1280" height="765" alt="[^"]+"></picture>`);

test("without scripts each page shows the captures of its default theme", () => {
  const landing = landingPage();
  for (const view of ["quick", "hex"]) assert.match(landing, picture(view, "system"));
  assert.match(landing, /<div class="pair" data-theme="system">/);
  const concept = documentHtml(makeDisk());
  for (const view of VIEWS) assert.match(concept, picture(view, "indigo"));
  assert.doesNotMatch(concept, /<img loading="lazy" loading/);
});

test("the concept's Markdown writes a capture as a picture, and no other folder's image", () => {
  for (const view of VIEWS) assert.match(renderMarkdown(README_MD), picture(view, "indigo"));
  assert.equal(renderMarkdown("![c](/shots/other.webp)"), "<p><u>c</u></p>");
  assert.match(shotPicture("hex", "paper", "A"), picture("hex", "paper"));
});

/** An element's attributes, reading back as the browser does: `src` as a whole address. */
function fakeElement(name, attributes, writes) {
  return {
    getAttribute: key => attributes[key] ?? null,
    setAttribute(key, value) { writes.push(`${name}.${key}`); attributes[key] = value; },
    get media() { return attributes.media; },
    get srcset() { return attributes.srcset ?? ""; },
    get src() { return attributes.src ? new URL(attributes.src, "https://site.test/").href : ""; }
  };
}

/** A stand-in for a `<picture>` of a capture under an element with `theme`. */
function fakePicture(view, theme) {
  const writes = [], themed = { dataset: { theme } };
  const source = fakeElement("source", { media: SYSTEM_DARK }, writes), img = fakeElement("img", {}, writes);
  const element = {
    dataset: { shot: view },
    closest: selector => (selector === "[data-theme]" ? themed : null),
    querySelector: selector => (selector === "source" ? source : img)
  };
  return { element, themed, writes, source, img };
}

test("a picture takes its theme's captures, and Light or Dark over the system when chosen", () => {
  const fake = fakePicture("quick", "lichen");
  for (const [appearance, media] of [["auto", SYSTEM_DARK], ["light", "not all"], ["dark", "all"], [undefined, SYSTEM_DARK]]) {
    showShot(fake.element, appearance);
    assert.equal(fake.source.media, media, appearance);
    assert.equal(fake.source.srcset, "/shots/quick-lichen-dark.webp");
    assert.equal(fake.img.getAttribute("src"), "/shots/quick-lichen-light.webp");
  }
});

test("a change of theme or appearance, and new markup, show the captures without a reload", () => {
  const fake = fakePicture("hex", "indigo"), root = { dataset: {} };
  let observed, options;
  const Observer = class {
    constructor(callback) { this.callback = callback; }
    observe(target, given) { observed = () => this.callback(); options = given; assert.equal(target, root); }
  };
  watchShots({ documentElement: root, querySelectorAll: () => [fake.element] }, Observer);
  assert.equal(fake.img.getAttribute("src"), "/shots/hex-indigo-light.webp");
  assert.deepEqual(options, { subtree: true, childList: true, attributes: true, attributeFilter: ["data-theme", "data-appearance"] });
  fake.themed.dataset.theme = "kiln";
  root.dataset.appearance = "dark";
  observed();
  assert.equal(fake.img.getAttribute("src"), "/shots/hex-kiln-light.webp");
  assert.equal(fake.source.media, "all");
  fake.writes.length = 0;
  observed();
  assert.deepEqual(fake.writes, [], "nothing is written, so nothing loads again, while nothing changed");
});
