// The concept's X-ray on a touch screen.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { windowFacts } from "./public/concept/facts.js";
import { fadeOnScroll, STILL_MS } from "./public/concept/fade.js";
import { MODULES } from "./public/concept/modules.js";

const page = name => readFileSync(new URL("./public/concept/" + name, import.meta.url), "utf8");

/** A button, something to scroll under it and the class that says the button has faded. */
function fading(context) {
  context.mock.timers.enable({ apis: ["setTimeout"] });
  const classes = new Set();
  const button = {
    classList: {
      add: name => classes.add(name),
      remove: name => classes.delete(name)
    }
  };
  const listener = fadeOnScroll(button);
  const list = { scrollTop: 0 };
  return {
    list,
    scroll(to, target = list) { target.scrollTop = to; listener({ target }); },
    faded: () => classes.has("faded"),
    wait: ms => context.mock.timers.tick(ms)
  };
}

test("the button fades while something scrolls down, and comes back once it stops", context => {
  const under = fading(context);
  under.scroll(40);
  assert.ok(under.faded());
  under.wait(STILL_MS - 1);
  under.scroll(80);
  under.wait(STILL_MS - 1);
  assert.ok(under.faded(), "still scrolling");
  under.wait(1);
  assert.ok(!under.faded());
});

test("scrolling up brings the button back at once", context => {
  const under = fading(context);
  under.scroll(80);
  under.scroll(60);
  assert.ok(!under.faded());
});

test("a sideways scroll, and each scroller's own position, leave the button alone", context => {
  const under = fading(context);
  under.scroll(0);
  assert.ok(!under.faded(), "sideways");
  under.scroll(200);
  under.wait(STILL_MS);
  under.scroll(30, { scrollTop: 0 });
  assert.ok(under.faded(), "another scroller goes down from its own top");
});

test("a touch screen's X-Ray button is at the bottom right, large enough for a thumb", () => {
  const LEAST_TARGET_PX = 44;
  assert.match(page("index.html"), /<button class="xray-fab" id="xray-fab" aria-pressed="false"[^>]*>X-Ray<\/button>/);
  const [, rule] = page("concept.css").match(/\n  \.xray-fab \{([^}]*)\}/);
  for (const side of ["width", "height"]) {
    assert.ok(Number(rule.match(new RegExp(`\\b${side}: (\\d+)px`))[1]) >= LEAST_TARGET_PX, side);
  }
  assert.match(rule, /position: fixed/);
  assert.match(rule, /\bright: /);
  assert.match(rule, /\bbottom: /);
});

test("on a phone, X-ray's README scrolls with the finger, with nothing held at the top", () => {
  const css = page("concept.css");
  const pinned = css.indexOf("\n.readme-part > .technical {");
  const phone = css.match(/@media \(max-width: 779px\), \(pointer: coarse\) and \(max-height: 480px\) \{\n([\s\S]*?)\n\}/);
  // After the rule that pins the technical versions, or it wouldn't undo it.
  assert.ok(phone && phone.index > pinned);
  assert.match(phone[1], /\.readme-part > \.technical \{ position: relative; top: 0; \}/);
  // The hidden section keeps its blocks' outlines, so that no stretch of the scroll is empty.
  assert.match(phone[1], /\.readme-part > \.swap-app :where\([^)]*\)::after \{[^}]*border: [^}]*visibility: visible/);
});

test("on a phone, a list of the modules takes the tags' place", () => {
  const css = page("concept.css");
  const [, widest, phone] = css.match(/@media \(max-width: (\d+)px\) \{\n  \/\* A phone[^*]*\*\/\n([\s\S]*?)\n\}/);
  assert.match(windowFacts(Number(widest), 800, 1), /· phone ·/);
  assert.doesNotMatch(windowFacts(Number(widest) + 1, 800, 1), /· phone ·/);
  assert.match(phone, /\.xray-tags \{ display: none; \}/);
  assert.match(phone, /\.module-columns \{[^}]*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\)/);
  // A module's whole card takes a finger, not its name alone.
  assert.match(phone, /\.module-list a::after \{[^}]*position: absolute; inset: 0;/);
  assert.match(css, /\n\.module-list \{ display: none; \}/);
});

test("on a phone, the modules are listed in the page, and nothing lies over it", async () => {
  // The map beside a wide window is never brought over a narrow one.
  assert.doesNotMatch(page("concept.css"), /\.module-map \{[^}]*display: block/);
  const mock = await mountConcept({ width: 375 });
  assert.equal(mock.$$("#right-body .module-list").length, 1, "in the architecture version alone");
  assert.equal(mock.$$("#right-body .technical .module-list li").length, MODULES.length);

  mock.click("#xray-fab");
  mock.$("#right-body .module-list a").focus();
  mock.key("Escape");
  assert.equal(mock.active(), mock.$("#right-pane"), "a hidden card can't keep the keyboard");
});
