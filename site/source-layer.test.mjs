// X-ray's layer over a Markdown page: when it's drawn, where its links lead and what a tap does.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { TOPIC_PARTS } from "./public/concept/page-parts.js";

/** The page with frames drawn at once, on a screen that a finger or a mouse points at. */
async function opened({ finger = false, hash = "#under-the-hood" } = {}) {
  const page = await mountConcept({ hash });
  Object.assign(globalThis, {
    requestAnimationFrame: run => run(),
    getComputedStyle: () => ({}),
    matchMedia: () => ({ matches: finger })
  });
  return page;
}
const blocks = page => page.$$("#preview-scroll .source-block");
const addresses = links => links.map(link => link.getAttribute("href"));

test("the source is drawn once X-ray is on, a block for each of the page's own", async () => {
  const page = await opened();
  assert.equal(blocks(page).length, 0);
  page.click("#xray-toggle");
  assert.equal(blocks(page).length, page.$("#preview-scroll .md-view").children.length);
  assert.equal(page.$$(".source-layer").length, 1);
});

test("a heading of a topic is marked for its tag", async () => {
  const page = await mountConcept();
  Object.assign(globalThis, { requestAnimationFrame: run => run(), getComputedStyle: () => ({}), matchMedia: () => ({ matches: false }) });
  page.click("#xray-toggle");
  const marked = page.$$(".source-layer .source-topic").map(mark => mark.dataset.part);
  // Every topic is on the README, where a heading that changes would lose its tag.
  assert.deepEqual([...marked].sort(), TOPIC_PARTS.map(({ id }) => id).sort());
});

test("the source's links have the page's addresses and lead where they do", async () => {
  const page = await opened();
  page.click("#xray-toggle");
  const links = page.$$(".source-layer a");
  assert.ok(links.length > 0);
  assert.deepEqual(addresses(links), addresses(page.$$("#preview-scroll .md-view a")));
  assert.ok(page.click(links.find(link => link.textContent === "Limits")).defaultPrevented);
  assert.equal(page.selected("left"), "Limits.md");
  // The new page has a layer of its own.
  assert.match(blocks(page)[0].textContent, /# Limits/);
});

test("a finger's tap shows one block's bytes at a time, and a second tap hides them", async () => {
  const page = await opened({ finger: true });
  page.click("#xray-toggle");
  const shown = () => blocks(page).filter(block => block.classList.contains("on"));
  const [first, second] = blocks(page);
  page.click(first);
  assert.deepEqual(shown(), [first]);
  page.click(second);
  assert.deepEqual(shown(), [second]);
  page.click(second);
  assert.deepEqual(shown(), []);
});

test("a mouse's click leaves the bytes to pointing", async () => {
  const page = await opened();
  page.click("#xray-toggle");
  page.click(blocks(page)[0]);
  assert.ok(blocks(page).every(block => !block.classList.contains("on")));
});

test("code wraps as the page's own does, inside the same padding", async () => {
  const page = await opened({ hash: "" });
  const own = { whiteSpace: "pre-wrap", overflowWrap: "anywhere", lineHeight: "18px", paddingTop: "10px", paddingRight: "12px",
    paddingLeft: "12px", borderTopWidth: "1px" };
  globalThis.getComputedStyle = () => own;
  page.click("#xray-toggle");
  const code = page.$("#preview-scroll .source-code .source-text");
  assert.equal(code.style.whiteSpace, "pre-wrap");
  assert.equal(code.style.overflowWrap, "anywhere");
  assert.equal(code.style.inset, "-7px 13px auto 13px");
});

test("bytes too many for their block at the smallest type run past it", async () => {
  const page = await opened();
  const element = Object.getPrototypeOf(page.$("#preview-scroll .md-view"));
  const height = Object.getOwnPropertyDescriptor(element, "scrollHeight");
  Object.defineProperty(element, "scrollHeight", { configurable: true, get: () => 5000 });
  try {
    page.click("#xray-toggle");
    assert.ok(page.$$("#preview-scroll .source-bytes").every(bytes => bytes.classList.contains("spills")));
  } finally {
    Object.defineProperty(element, "scrollHeight", height);
  }
});

test("pointing at a block leaves its links under the pointer", () => {
  const css = readFileSync(new URL("./public/concept/concept.css", import.meta.url), "utf8");
  assert.match(css, /\.source-block:hover[^{]*\.source-text \{ opacity: 0; \}/);
  assert.match(css, /\.source-block \.source-bytes \{[^}]*pointer-events: none;/);
  assert.match(css, /\.source-block pre\.spills \{[^}]*bottom: auto;[^}]*overflow: visible;/);
});
