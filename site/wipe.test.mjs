// The handle that wipes the concept's X-ray across the window.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { createWipe, LINGER_MS, SLOP_PX, SNAP_PX } from "./public/concept/wipe.js";

const WIDTH = 400;
const HALF = WIDTH / 2;

/** A wipe over a window, its X-ray's lock, and what it has asked to have copied. */
function visit(context) {
  context.mock.timers.enable({ apis: ["setTimeout"] });
  const style = {}, marks = new Set();
  const root = {
    style: { setProperty: (name, value) => { style[name] = value; } },
    toggleAttribute: (name, on) => on ? marks.add(name) : marks.delete(name)
  };
  const drawn = [];
  let locked = false, shows = 0, wipe;
  const twin = { draw: source => drawn.push(source), clear: () => { drawn.length = 0; } };
  // As on the page, the wipe hears of the lock as soon as it changes.
  const toggleLock = () => { locked = !locked; wipe.follow(locked); };
  wipe = createWipe({
    root, twin, sources: ["window", "tags"], width: () => WIDTH,
    isLocked: () => locked, toggleLock, onShow: () => shows++
  });
  const drag = (from, ...to) => {
    wipe.press({ clientX: from });
    for (const clientX of to) wipe.move({ clientX });
    wipe.release();
  };
  return {
    wipe, drag, toggleLock,
    locked: () => locked,
    share: () => style["--wipe"],
    marked: () => marks.has("data-wipe"),
    copied: () => drawn.join(" "),
    shows: () => shows,
    wait: ms => context.mock.timers.tick(ms)
  };
}

test("dragging the handle shows the blueprint beside the app, where it is left", context => {
  const page = visit(context);
  page.drag(WIDTH, HALF);
  assert.equal(page.share(), "50%");
  assert.ok(page.marked() && page.wipe.showing());
  assert.equal(page.copied(), "window tags");
  assert.equal(page.shows(), 1);
  assert.ok(!page.locked());
  page.drag(HALF, HALF / 2);
  assert.equal(page.share(), "25%");
  assert.equal(page.shows(), 1, "the copy is drawn once, and kept in step after");
});

test("a tap on the handle does nothing", context => {
  const page = visit(context);
  page.drag(WIDTH, WIDTH - SLOP_PX);
  assert.equal(page.share(), undefined);
  assert.ok(!page.wipe.showing());
});

test("let go by the left side, the handle locks X-ray, and the copy goes once it has faded in", context => {
  const page = visit(context);
  page.drag(WIDTH, HALF, SNAP_PX);
  assert.ok(page.locked());
  assert.equal(page.share(), "0%");
  assert.ok(!page.marked() && !page.wipe.showing());
  page.wait(LINGER_MS - 1);
  assert.equal(page.copied(), "window tags", "covers the window while X-ray's colors fade in");
  page.wait(1);
  assert.equal(page.copied(), "");
});

test("all the way across, the blueprint covers the window, and locks only once let go", context => {
  const page = visit(context);
  page.wipe.press({ clientX: WIDTH });
  page.wipe.move({ clientX: -10 });
  assert.equal(page.share(), "0%");
  assert.ok(page.wipe.showing() && !page.locked());
  page.wipe.release();
  assert.ok(page.locked());
});

test("let go by the right side, the handle leaves the app alone", context => {
  const page = visit(context);
  page.drag(WIDTH, HALF, WIDTH - SNAP_PX);
  assert.equal(page.share(), "100%");
  assert.ok(!page.locked() && !page.marked());
});

test("dragging from a locked X-ray unlocks it and wipes it away", context => {
  const page = visit(context);
  page.toggleLock();
  assert.equal(page.share(), "0%");
  page.wipe.press({ clientX: 0 });
  page.wipe.move({ clientX: HALF });
  assert.ok(!page.locked());
  assert.equal(page.share(), "50%");
  page.wipe.move({ clientX: WIDTH });
  page.wipe.release();
  assert.equal(page.share(), "100%");
  assert.ok(!page.locked() && !page.wipe.showing());
});

test("locking or closing ends a wipe left part way", context => {
  const page = visit(context);
  page.drag(WIDTH, HALF);
  page.toggleLock();
  assert.equal(page.share(), "0%");
  assert.ok(!page.wipe.showing());
  page.toggleLock();
  assert.equal(page.share(), "100%");
  page.drag(WIDTH, HALF);
  page.wipe.close();
  assert.equal(page.share(), "100%");
  assert.ok(!page.marked());
});

test("a wipe begun again keeps the copy it is drawing", context => {
  const page = visit(context);
  page.drag(WIDTH, HALF);
  page.wipe.close();
  page.drag(WIDTH, HALF);
  page.wait(LINGER_MS);
  assert.equal(page.copied().startsWith("window"), true);
});

test("a move with no press on the handle is nothing to the wipe", context => {
  const page = visit(context);
  page.wipe.move({ clientX: HALF });
  page.wipe.release();
  assert.equal(page.share(), undefined);
});

const page = name => readFileSync(new URL("./public/concept/" + name, import.meta.url), "utf8");

test("the handle is a touch screen's, takes touches on its grip alone and lets a finger scroll", () => {
  const css = page("concept.css");
  assert.match(css, /\n\.wipe-handle \{ display: none; \}/);
  const [, handle] = css.match(/\n  \.wipe-handle \{([^}]*)\}/);
  assert.match(handle, /pointer-events: none/);
  const [, grip] = css.match(/\n  \.wipe-grip \{([^}]*)\}/);
  assert.match(grip, /pointer-events: auto/);
  assert.match(grip, /touch-action: pan-y/);
  assert.match(page("index.html"), /<div class="wipe skin" id="xray-wipe" data-xray="locked" aria-hidden="true" inert><\/div>/);
});
