// The folder trees beside the current website and beside the concept's window.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const SIDE_WIDTH = 1600, ROW_HEIGHT = 500, SHORT_ROW_HEIGHT = 60;
const CURRENT_REACH = 740, WIDER = { "--tree-reach": "1600", "--tree-indent": "240", "--tree-spread": "0.14" };

const tree = (width) => {
  const svg = {
    innerHTML: "", dots: [],
    getBoundingClientRect: () => ({ width }),
    replaceChildren() { svg.innerHTML = ""; svg.dots = []; },
    append: dot => svg.dots.push(dot)
  };
  return svg;
};

// A plain script with no exports, so each run of it is one page load.
const script = new Function(readFileSync(new URL("./public/gutters.js", import.meta.url), "utf8"));

/** Draws the trees for a layout: how wide each side is, how tall its rows are and what its styles set. */
function draw({ rows = [ROW_HEIGHT], styles = {}, still = true } = {}) {
  const left = tree(SIDE_WIDTH), right = tree(SIDE_WIDTH), frame = { getBoundingClientRect: () => ({ top: 0 }) };
  let top = 0;
  const boxes = rows.map(height => {
    const box = { top, height };
    top += height;
    return { getBoundingClientRect: () => box };
  });
  let redraw;
  Object.assign(globalThis, {
    matchMedia: () => ({ matches: still, addEventListener() {} }),
    getComputedStyle: () => ({ getPropertyValue: name => styles[name] ?? "" }),
    ResizeObserver: class { constructor(callback) { redraw = callback; } observe() {} },
    document: {
      querySelector: selector => ({ ".frame": frame, ".tree-left": left, ".tree-right": right })[selector],
      querySelectorAll: selector => selector === ".row" ? boxes : [],
      createElementNS: () => ({ setAttribute() {}, animate: () => ({}) })
    }
  });
  script();
  redraw();
  return { left, right };
}

/** How far from the window the right tree goes. */
const furthest = svg => Math.max(...[...svg.innerHTML.matchAll(/[MH](\d+(?:\.\d+)?)/g)].map(match => Number(match[1])));
const roots = svg => svg.innerHTML.match(/v-15h6/g)?.length ?? 0;

test("a layout with wider sides can spread the trees further", () => {
  const usual = furthest(draw().right), wider = furthest(draw({ styles: WIDER }).right);
  assert.ok(usual <= CURRENT_REACH, `${usual}`);
  assert.ok(wider > CURRENT_REACH && wider < SIDE_WIDTH, `${wider}`);
});

test("a row too short for an entry gets no tree", () => {
  const { left, right } = draw({ rows: [SHORT_ROW_HEIGHT, ROW_HEIGHT] });
  assert.equal(roots(left), 1);
  assert.equal(roots(right), 1);
});

test("a file moves through each tree, except with reduced motion", () => {
  assert.equal(draw().left.dots.length, 0);
  assert.equal(draw({ still: false }).left.dots.length, 1);
});

test("the concept page gives the trees a frame that screen readers skip", () => {
  const html = readFileSync(new URL("./public/immersive/index.html", import.meta.url), "utf8");
  const [, desk] = html.match(/<div class="desk frame" aria-hidden="true">([\s\S]*?)<\/div>/) ?? [];
  assert.ok(desk, "the desk");
  for (const name of ["gutter tree-left", "gutter tree-right", "row"]) assert.ok(desk.includes(`class="${name}"`), name);
});
