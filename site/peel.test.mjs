import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const script = readFileSync(new URL("./public/peel.js", import.meta.url), "utf8");

class ClassList extends Set {
  remove(name) { this.delete(name); }
}

function landing(motion = true) {
  const window = new EventTarget();
  const link = Object.assign(new EventTarget(), { classList: new ClassList(), href: "/immersive/" });
  const body = { classList: new ClassList() };
  const visits = [];
  let animation, fallback;
  const frame = {
    animate() {
      animation = { cancel() { animation = undefined; } };
      return animation;
    }
  };
  runInNewContext(script, {
    window, document: { body, querySelector: selector => selector === ".peel" ? link : frame },
    matchMedia: () => ({ matches: motion }), location: { assign: url => visits.push(url) },
    setTimeout: callback => fallback = callback, clearTimeout: () => { fallback = undefined; }
  });
  function click(options = {}) {
    const event = new Event("click", { cancelable: true });
    return link.dispatchEvent(Object.assign(event, { button: 0 }, options));
  }
  return {
    click, visits, window,
    turning: () => body.classList.has("turning"),
    finish: () => animation.onfinish(),
    recover: () => fallback(),
    pending: () => Boolean(fallback)
  };
}

test("modified clicks, middle clicks and reduced motion keep native navigation", () => {
  const page = landing();
  for (const key of ["metaKey", "ctrlKey", "shiftKey", "altKey"]) {
    assert.ok(page.click({ [key]: true }));
  }
  assert.ok(page.click({ button: 1 }));
  assert.ok(landing(false).click());
  assert.equal(page.turning(), false);
  assert.deepEqual(page.visits, []);
});

test("one turn opens Immersive once, and Back restores the page", () => {
  const page = landing();
  assert.equal(page.click(), false);
  assert.equal(page.click(), false);
  assert.ok(page.turning());
  assert.deepEqual(page.visits, []);
  page.finish();
  assert.deepEqual(page.visits, ["/immersive/"]);
  page.window.dispatchEvent(new Event("pagehide"));
  assert.equal(page.turning(), false);
  assert.equal(page.pending(), false);
  assert.equal(page.click(), false);
  page.finish();
  assert.equal(page.visits.length, 2);
});

test("a stopped navigation releases the page and allows another attempt", () => {
  const page = landing();
  page.click();
  page.finish();
  assert.ok(page.pending());
  page.recover();
  assert.equal(page.turning(), false);
  page.click();
  page.finish();
  assert.deepEqual(page.visits, ["/immersive/", "/immersive/"]);
});
