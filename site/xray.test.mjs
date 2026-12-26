// How Option, the button and the window work the concept's X-ray.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { createXRay, optionKeyName, passFocus, TAP_MS } from "./public/concept/xray.js";

const SHORT_MS = TAP_MS / 6;
const LONG_MS = TAP_MS * 3;

const TEXT_FIELD = { matches: () => true };
const PAGE = { matches: () => false };

/** An X-ray with a clock of its own, and the keys and clicks a visitor gives it. */
function visit() {
  let now = 0, state = "off", heldBack = 0;
  const changes = [];
  const xray = createXRay({ onChange: next => { state = next; changes.push(next); }, onLinkClick: () => heldBack++ });
  const send = (handler, key, more) => {
    const event = {
      key, timeStamp: now, target: PAGE, repeat: false, ctrlKey: false, metaKey: false, shiftKey: false,
      defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, ...more,
    };
    xray[handler](event);
    return event;
  };
  const down = (key = "Alt", more) => send("keydown", key, more);
  const up = (key = "Alt", more) => send("keyup", key, more);
  const wait = ms => { now += ms; };
  /** Presses Option for `ms`, then pauses briefly. */
  const tap = (ms = SHORT_MS, more) => { down("Alt", more); wait(ms); up("Alt", more); wait(SHORT_MS); };
  /** Clicks a link, or a button, and says whether the click went through. */
  const click = (tagName, { altKey = true } = {}) => {
    let through = true;
    xray.click({
      altKey, target: { closest: selector => selector === "a[href]" && tagName === "a" },
      preventDefault() { through = false; }, stopPropagation() {},
    });
    return through;
  };
  return { xray, changes, down, up, wait, tap, click, state: () => state, heldBack: () => heldBack };
}

test("holding Option peeks until it is released", () => {
  const page = visit();
  page.down();
  assert.equal(page.state(), "peek");
  page.wait(LONG_MS);
  page.up();
  assert.equal(page.state(), "off");
});

test("a double-tap of Option locks, and one tap unlocks", () => {
  const page = visit();
  page.tap();
  assert.equal(page.state(), "off");
  page.tap();
  assert.equal(page.state(), "locked");
  page.wait(LONG_MS);
  page.tap();
  assert.equal(page.state(), "off");
  page.tap();
  assert.equal(page.state(), "off", "the unlocking tap doesn't start a double-tap");
});

test("taps further apart than the double-tap window don't lock", () => {
  const page = visit();
  page.tap();
  page.wait(TAP_MS);
  page.tap();
  assert.equal(page.state(), "off");
});

test("a hold is not a tap: it neither starts a double-tap nor unlocks", () => {
  const page = visit();
  page.tap(LONG_MS);
  page.tap();
  assert.equal(page.state(), "off");
  page.tap();
  assert.equal(page.state(), "locked");
  page.tap(LONG_MS);
  assert.equal(page.state(), "locked");
});

test("the button locks and unlocks, and so does Escape unlock", () => {
  const page = visit();
  page.xray.toggle();
  assert.equal(page.state(), "locked");
  page.xray.toggle();
  assert.equal(page.state(), "off");
  page.xray.toggle();
  page.down("Escape");
  assert.equal(page.state(), "off");
});

test("another key with Option cancels the peek until Option is released", () => {
  const page = visit();
  page.down();
  assert.equal(page.state(), "peek");
  page.down("Tab");
  assert.equal(page.state(), "off");
  page.down("Alt", { repeat: true });
  assert.equal(page.state(), "off", "Windows repeats a held Alt");
  page.up();
  page.tap();
  assert.equal(page.state(), "off", "the cancelled press was no tap");
});

test("another key between two taps makes them two single taps", () => {
  const page = visit();
  page.tap();
  page.down("a");
  page.tap();
  assert.equal(page.state(), "off");
});

test("Option pressed after another modifier is that shortcut, not a peek", () => {
  for (const held of ["ctrlKey", "metaKey", "shiftKey"]) {
    const page = visit();
    page.tap(SHORT_MS, { [held]: true });
    page.tap(SHORT_MS, { [held]: true });
    assert.deepEqual(page.changes, [], held);
  }
});

test("Option does nothing while typing in a field", () => {
  const page = visit();
  page.tap(SHORT_MS, { target: TEXT_FIELD });
  page.tap(SHORT_MS, { target: TEXT_FIELD });
  assert.deepEqual(page.changes, []);
  page.xray.toggle();
  page.tap(SHORT_MS, { target: TEXT_FIELD });
  assert.equal(page.state(), "locked");
});

test("leaving the page ends a peek, keeps a lock and forgets a tap", () => {
  const page = visit();
  page.down();
  page.xray.leave();
  assert.equal(page.state(), "off");
  page.up();
  page.tap();
  page.xray.leave();
  page.tap();
  assert.equal(page.state(), "off");
  page.xray.toggle();
  page.xray.leave();
  assert.equal(page.state(), "locked");
});

test("a press with a click in it is no tap", () => {
  const page = visit();
  page.xray.toggle();
  page.down();
  page.xray.pointerdown();
  page.up();
  assert.equal(page.state(), "locked");
});

test("releasing a peek keeps Alt from opening the browser's menu bar", () => {
  const page = visit();
  assert.ok(page.down().defaultPrevented);
  assert.ok(page.up().defaultPrevented);
  assert.ok(!page.down("Alt", { target: TEXT_FIELD }).defaultPrevented);
  assert.ok(!page.up("Alt", { target: TEXT_FIELD }).defaultPrevented);
  page.down();
  page.down("d");
  assert.ok(!page.up().defaultPrevented, "a shortcut is the browser's own");
});

test("an Option-click on a link during a peek is held back", () => {
  const page = visit();
  page.down();
  assert.ok(!page.click("a"));
  assert.equal(page.heldBack(), 1);
  assert.equal(page.state(), "peek");
  assert.ok(page.click("button"), "buttons download nothing");
  assert.ok(page.click("a", { altKey: false }));
  assert.equal(page.heldBack(), 1);
});

test("a click on a link is the browser's own when X-ray isn't peeking", () => {
  const page = visit();
  assert.ok(page.click("a"), "off");
  page.xray.toggle();
  page.down();
  assert.ok(page.click("a"), "locked");
  page.xray.toggle();
  page.down("Tab");
  assert.ok(page.click("a"), "cancelled");
  assert.equal(page.heldBack(), 0);
});

test("the Option key is called Alt off Apple's systems", () => {
  for (const platform of ["MacIntel", "iPhone", "iPad"]) assert.equal(optionKeyName(platform), "⌥", platform);
  for (const platform of ["Win32", "Linux x86_64", "Linux armv81", ""]) assert.equal(optionKeyName(platform), "Alt", platform);
});

/** A part and its counterpart in their shared cell, and which of them was given the focus. */
function swapCell() {
  const cell = { given: null, querySelector: selector => side(selector.slice(1)) };
  const side = name => ({
    classList: { contains: other => other === name }, parentElement: cell, closest: () => null,
    focus() { cell.given = name; }
  });
  return { cell, app: side("swap-app"), xray: side("swap-xray") };
}

test("a part that trades places passes its focus to its counterpart, and back", () => {
  const { cell, app, xray } = swapCell();
  passFocus(app, true);
  assert.equal(cell.given, "swap-xray");
  passFocus(xray, false);
  assert.equal(cell.given, "swap-app");
});

test("a link in a page that gives way to its source leaves its focus to the pane", () => {
  const given = [];
  const link = {
    classList: { contains: () => false },
    closest: selector => selector === "#preview-scroll .md-view" ? {} : { focus: () => given.push(selector) }
  };
  passFocus(link, false);
  assert.deepEqual(given, []);
  passFocus(link, true);
  assert.deepEqual(given, [".pane"]);
});

test("focus stays where it is on anything that stays in sight", () => {
  const { cell, app, xray } = swapCell();
  passFocus(app, false);
  passFocus(xray, true);
  passFocus(null, true);
  passFocus({ classList: { contains: () => false }, closest: () => null }, true);
  assert.equal(cell.given, null);
});

test("what the page is about chooses where its tags go after all of the window's parts", async () => {
  const { PARTS } = await import("./public/concept/parts.js");
  const first = PARTS.findIndex(part => part.isInPage);
  assert.ok(first > 0);
  assert.deepEqual(PARTS.slice(first).filter(part => !part.isInPage), []);
});

test("pointing at a list's row opens no card, which its tag alone does", async () => {
  const { mountConcept } = await import("./concept-stub.mjs");
  const { PARTS, TAB_ORDER } = await import("./public/concept/parts.js");
  const { createTags } = await import("./public/concept/tags.js");
  const page = await mountConcept(), layer = document.createElement("div");
  layer.append(document.createElement("svg"));
  const tags = createTags(layer, PARTS, { order: TAB_ORDER, onDrawn() {} });
  assert.equal(tags.partOf(page.$("#left-tbody tr")), null);
  const tag = layer.children[1 + TAB_ORDER.indexOf("rows")];
  assert.equal(tags.partOf(tag).id, "rows");
});
