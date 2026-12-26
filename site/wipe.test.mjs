// The handle that wipes the concept's X-ray across the window.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { createWipe, LINGER_MS, SLOP_PX, SNAP_PX } from "./public/immersive/wipe.js";

const WIDTH = 400;
const HALF = WIDTH / 2;
/** The grip's size and height on the screen; it moves from inside the right side to inside the left. */
const GRIP = { width: 44, top: 100, height: 72 };
const GRIP_MIDDLE = GRIP.top + GRIP.height / 2;

/** A touch of the page's: its fingers, and whether the wipe kept it from the browser. */
function touch(...fingers) {
  const event = {
    touches: fingers.map(([clientX, clientY = GRIP_MIDDLE]) => ({ clientX, clientY })),
    cancelable: true, kept: false,
    preventDefault() { event.kept = true; }
  };
  return event;
}

/** A wipe over a window, its X-ray's lock, and what it has asked to have copied. */
function visit(context, { isButton = false } = {}) {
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
  const grip = () => {
    const share = parseFloat(style["--wipe"] ?? "100%") / 100;
    const left = share * (WIDTH - GRIP.width);
    return { left, right: left + GRIP.width, top: GRIP.top, bottom: GRIP.top + GRIP.height };
  };
  wipe = createWipe({
    root, twin, sources: ["window", "tags"], width: () => WIDTH, grip,
    isButton: () => isButton, isLocked: () => locked, toggleLock, onShow: () => shows++
  });
  /** Sends a finger down, along and up, and returns what became of each. */
  const drag = (from, ...to) => {
    const events = [from, ...to].map(point => touch([point].flat()));
    const [down, ...moves] = events;
    wipe.press(down);
    for (const move of moves) wipe.move(move);
    const up = touch();
    wipe.release(up);
    return [...moves, up].map(event => event.kept);
  };
  /** Where a finger comes down on the grip. */
  const on = () => (grip().left + grip().right) / 2;
  return {
    wipe, drag, on, toggleLock,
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
  page.drag(page.on(), HALF);
  assert.equal(page.share(), "50%");
  assert.ok(page.marked() && page.wipe.showing());
  assert.equal(page.copied(), "window tags");
  assert.equal(page.shows(), 1);
  assert.ok(!page.locked());
  page.drag(page.on(), HALF / 2);
  assert.equal(page.share(), "25%");
  assert.equal(page.shows(), 1, "the copy is drawn once, and kept in step after");
});

test("a tap on the handle does nothing, to the app under it too", context => {
  const page = visit(context);
  assert.deepEqual(page.drag(page.on()), [true], "no click is made of it");
  page.drag(page.on(), page.on() - SLOP_PX);
  assert.equal(page.share(), undefined);
  assert.ok(!page.wipe.showing());
});

test("a tap on a grip that's a button is the button's own, and a drag from it the wipe's", context => {
  const page = visit(context, { isButton: true });
  assert.deepEqual(page.drag(page.on()), [false], "the button is clicked");
  assert.equal(page.drag(page.on(), page.on() - SLOP_PX).at(-1), false, "a finger that barely moves taps");
  assert.equal(page.share(), undefined);
  assert.deepEqual(page.drag(page.on(), HALF), [true, true]);
  assert.equal(page.share(), "50%");
});

test("a finger that goes up or down from the grip is the page's, to scroll with", context => {
  const page = visit(context);
  const from = page.on();
  assert.deepEqual(page.drag(from, [from - 2, GRIP_MIDDLE - 40], [HALF, GRIP_MIDDLE - 80]), [false, false, false]);
  assert.equal(page.share(), undefined);
});

test("a finger that goes sideways from the grip is the wipe's, whatever it does next", context => {
  const page = visit(context);
  const from = page.on();
  assert.deepEqual(page.drag(from, [from - 2, GRIP_MIDDLE + 1], [HALF, GRIP_MIDDLE - 80]), [true, true, true]);
  assert.equal(page.share(), "50%");
});

test("a touch off the grip, or of two fingers, is the page's", context => {
  const page = visit(context);
  assert.deepEqual(page.drag(HALF, HALF / 2), [false, false]);
  assert.deepEqual(page.drag([page.on(), GRIP.top - 1], [HALF, GRIP.top - 1]), [false, false]);
  page.wipe.press(touch([page.on()], [HALF]));
  page.wipe.move(touch([HALF]));
  assert.equal(page.share(), undefined);
  assert.ok(!page.wipe.holds({ clientX: HALF, clientY: GRIP_MIDDLE }));
  assert.ok(page.wipe.holds({ clientX: page.on(), clientY: GRIP_MIDDLE }));
});

test("let go by the left side, the handle locks X-ray, and the copy goes once it has faded in", context => {
  const page = visit(context);
  page.drag(page.on(), HALF, SNAP_PX);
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
  page.wipe.press(touch([page.on()]));
  page.wipe.move(touch([-10]));
  assert.equal(page.share(), "0%");
  assert.ok(page.wipe.showing() && !page.locked());
  page.wipe.release(touch());
  assert.ok(page.locked());
});

test("let go by the right side, the handle leaves the app alone", context => {
  const page = visit(context);
  page.drag(page.on(), HALF, WIDTH - SNAP_PX);
  assert.equal(page.share(), "100%");
  assert.ok(!page.locked() && !page.marked());
});

test("dragging from a locked X-ray unlocks it and wipes it away", context => {
  const page = visit(context);
  page.toggleLock();
  assert.equal(page.share(), "0%");
  page.wipe.press(touch([page.on()]));
  page.wipe.move(touch([HALF]));
  assert.ok(!page.locked());
  assert.equal(page.share(), "50%");
  page.wipe.move(touch([WIDTH]));
  page.wipe.release(touch());
  assert.equal(page.share(), "100%");
  assert.ok(!page.locked() && !page.wipe.showing());
});

test("locking or closing ends a wipe left part way", context => {
  const page = visit(context);
  page.drag(page.on(), HALF);
  page.toggleLock();
  assert.equal(page.share(), "0%");
  assert.ok(!page.wipe.showing());
  page.toggleLock();
  assert.equal(page.share(), "100%");
  page.drag(page.on(), HALF);
  page.wipe.close();
  assert.equal(page.share(), "100%");
  assert.ok(!page.marked());
});

test("a wipe begun again keeps the copy it is drawing", context => {
  const page = visit(context);
  page.drag(page.on(), HALF);
  page.wipe.close();
  page.drag(page.on(), HALF);
  page.wait(LINGER_MS);
  assert.equal(page.copied().startsWith("window"), true);
});

const page = name => readFileSync(new URL("./public/immersive/" + name, import.meta.url), "utf8");

test("the handle is a touch screen's, and takes no touches from the page under it", () => {
  const css = page("immersive.css");
  assert.match(css, /\n\.wipe-handle \{ display: none; \}/);
  const [, handle] = css.match(/\n  \.wipe-handle \{([^}]*)\}/);
  assert.match(handle, /pointer-events: none/);
  const [, grip] = css.match(/\n  \.wipe-grip \{([^}]*)\}/);
  assert.doesNotMatch(grip, /pointer-events|touch-action/);
  assert.match(page("index.html"), /<div class="wipe skin" id="xray-wipe" data-xray="locked" aria-hidden="true" inert><\/div>/);
});
