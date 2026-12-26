// What X-ray draws inside the page's surfaces: they fade and show their insides, and nothing
// changes size. Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const page = name => readFileSync(new URL("./public/concept/" + name, import.meta.url), "utf8");
const ON = ':root:not([data-xray="off"]), .wipe';

/** The stylesheet's rules, each a selector and its declarations, without its nesting block. */
function insideRules() {
  const css = page("inside.css").replace(/\/\*[\s\S]*?\*\//g, "").trim();
  const start = css.indexOf(ON + " {");
  assert.equal(css.slice(0, Math.max(start, 0)).trim(), "", "everything is inside the X-ray block");
  assert.equal(start, 0);
  const body = css.slice(css.indexOf("{") + 1, css.lastIndexOf("}"));
  return [...body.matchAll(/([^{}]+)\{([^{}]*)\}/g)].map(([, selector, declarations]) => ({
    selector: selector.trim(),
    properties: declarations.split(";").map(line => line.split(":")[0].trim()).filter(Boolean),
    declarations
  }));
}

/** What changes how an element looks and never its box, or the boxes around it. */
const PAINT = /^(--[\w-]+|background-(image|size|position|attachment|repeat)|outline(-offset)?|opacity|filter|text-shadow|-webkit-text-fill-color|visibility|counter-(reset|increment)|position)$/;

test("X-ray changes no box: elements are only repainted, and what's added is out of the flow", () => {
  const rules = insideRules();
  assert.ok(rules.length);
  for (const { selector, properties, declarations } of rules) {
    if (/::(before|after)$/.test(selector)) {
      // A rule that only words one, or takes it away, makes no box of its own.
      if (properties.some(name => /^(inset|border|padding)/.test(name))) assert.match(declarations, /position: absolute;/, selector);
      continue;
    }
    for (const property of properties) assert.match(property, PAINT, `${selector}: ${property}`);
    if (properties.includes("position")) assert.match(declarations, /position: relative;/, selector);
  }
});

test("every surface of the page shows its insides", () => {
  const selectors = insideRules().map(rule => rule.selector).join("\n");
  const surfaces = [".app-shell", ".md-view", ".file-row", ".file-table th", ".pane-footer",
    ".fkey-btn", ".seg-btn", ".code-body", ".editor-textarea", ".hex-byte", ".hex-ch", ".inspector", ".card"];
  for (const surface of surfaces) assert.ok(selectors.includes(surface), surface);
});

test("the README stays under its technical versions, at every width", () => {
  const rule = insideRules().find(({ selector }) => selector === ".readme-part > .swap-app");
  assert.match(rule.declarations, /--shown: 1;/);
  assert.match(page("concept.css"), /\.swap > \.swap-app \{ opacity: var\(--shown, 0\);/);
  assert.doesNotMatch(page("concept.css"), /\.readme-part > \.swap-app :where/);
});

test("the page takes the insides after its own styles", () => {
  const html = page("index.html");
  assert.ok(html.indexOf("/concept/inside.css") > html.indexOf("/concept/concept.css"));
});

test("one rule under each line of text, and no grid of columns over it", () => {
  for (const { selector, declarations } of insideRules()) {
    assert.ok((declarations.match(/repeating-linear-gradient/g) ?? []).length <= 1, selector);
    assert.doesNotMatch(declarations, /linear-gradient\(90deg/, selector);
  }
});

test("a block is labelled by its kind alone, as numbers would skip the blocks under a card", () => {
  assert.doesNotMatch(page("inside.css"), /counter\(block\)|counter-(reset|increment): block/);
});

test("prose is boxed by block, and only source text is ruled by line", () => {
  const ruled = insideRules().filter(({ declarations }) => declarations.includes("repeating-linear-gradient"));
  assert.ok(ruled.length);
  for (const { selector } of ruled) assert.doesNotMatch(selector, /\.md-view|\.card|\.inspector|\.pane-footer/);
});

test("the surface's text is soft, and what X-ray adds over it is sharp", () => {
  const rules = insideRules();
  const surface = rules.find(({ selector }) => selector === ".app-shell");
  assert.match(surface.declarations, /-webkit-text-fill-color: transparent;/);
  assert.match(surface.declarations, /text-shadow: 0 0 var\(--soft\) currentColor;/);
  const sharp = rules.filter(({ declarations }) => declarations.includes("text-shadow: none;"));
  const selectors = sharp.map(rule => rule.selector).join(", ");
  for (const added of [".technical", ".xray-facts", ".swap-xray", "#btn-copy-build", "#xray-toggle", ".xray-fab", "::after"]) assert.ok(selectors.includes(added), added);
});

// Browsers give controls no text shadow of their own to inherit, which would leave them blank.
test("buttons and fields take the soft text too", () => {
  const rule = insideRules().find(({ selector }) => selector === ".app-shell :where(button, input, textarea, select)");
  assert.match(rule?.declarations ?? "", /text-shadow: inherit;/);
});
