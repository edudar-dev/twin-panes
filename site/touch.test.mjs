// The concept's X-ray on a touch screen.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { windowFacts } from "./public/immersive/facts.js";
import { fadeOnScroll, STILL_MS } from "./public/immersive/fade.js";
import { MODULES } from "./public/immersive/modules.js";
import { createTagTouch } from "./public/immersive/tag-touch.js";

const page = name => readFileSync(new URL("./public/immersive/" + name, import.meta.url), "utf8");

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
  const [, rule] = page("immersive.css").match(/\n  \.xray-fab \{([^}]*)\}/);
  for (const side of ["width", "height"]) {
    assert.ok(Number(rule.match(new RegExp(`\\b${side}: (\\d+)px`))[1]) >= LEAST_TARGET_PX, side);
  }
  assert.match(rule, /position: fixed/);
  assert.match(rule, /\bright: /);
  assert.match(rule, /\bbottom: /);
  // Otherwise iOS Safari zooms the page in when X-Ray is turned on and off in two quick taps.
  assert.match(rule, /touch-action: manipulation;/);
});

/** The type size the concept's style sheet gives a selector: on a touch screen, or anywhere else. */
function typeSize(selector, { touch }) {
  const css = page("immersive.css").replace(/\/\*[\s\S]*?\*\//g, "");
  const media = /@media ([^{]+)\{((?:[^{}]*\{[^{}]*\})*)[^{}]*\}/g;
  // A touch screen's rules stay where they are, so that the last to name the selector wins.
  const rules = css.replace(media, (_, query, inside) => (touch && query.trim() === "(pointer: coarse)" ? inside : ""));
  const sizes = [...rules.matchAll(/([^{}]+)\{([^{}]*)\}/g)]
    .filter(([, selectors]) => selectors.split(",").some(each => each.trim() === selector))
    .flatMap(([, , body]) => [...body.matchAll(/\bfont-size: ([\d.]+)px/g)].map(match => Number(match[1])));
  return sizes.at(-1);
}

test("a touch screen's text fields have type large enough that iOS Safari doesn't zoom to them", () => {
  const LEAST_UNZOOMED_PX = 16;
  const DESKTOP_PX = 12.5;
  // The editor's line numbers and its measuring copy of the text go with the text they follow.
  for (const selector of ["#prompt-input", ".editor-textarea", ".editor-gutter", ".editor-measure"]) {
    assert.equal(typeSize(selector, { touch: true }), LEAST_UNZOOMED_PX, selector);
    assert.equal(typeSize(selector, { touch: false }), DESKTOP_PX, selector);
  }
  // An inline size would win over the style sheet's.
  assert.doesNotMatch(page("index.html").match(/<input type="text" id="prompt-input"[^>]*>/)[0], /font-size/);
  assert.doesNotMatch(page("index.html").match(/<meta name="viewport"[^>]*>/)[0], /user-scalable|maximum-scale/);
});

test("on a phone, X-ray's README scrolls with the finger, with nothing held at the top", () => {
  const css = page("immersive.css");
  const pinned = css.indexOf("\n.readme-part > .technical {");
  const phone = css.match(/@media \(max-width: 779px\), \(pointer: coarse\) and \(max-height: 480px\) \{\n([\s\S]*?)\n\}/);
  // After the rule that pins the technical versions, or it wouldn't undo it.
  assert.ok(phone && phone.index > pinned);
  assert.match(phone[1], /\.readme-part > \.technical \{ position: relative; top: 0; \}/);
  // The hidden section keeps its blocks' outlines, so that no stretch of the scroll is empty.
  assert.match(phone[1], /\.readme-part > \.swap-app :where\([^)]*\)::after \{[^}]*border: [^}]*visibility: visible/);
});

test("on a phone, a list of the modules takes the tags' place", () => {
  const css = page("immersive.css");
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
  assert.doesNotMatch(page("immersive.css"), /\.module-map \{[^}]*display: block/);
  const mock = await mountConcept({ width: 375 });
  assert.equal(mock.$$("#right-body .module-list").length, 1, "in the architecture version alone");
  assert.equal(mock.$$("#right-body .technical .module-list li").length, MODULES.length);

  mock.click("#xray-fab");
  mock.$("#right-body .module-list a").focus();
  mock.key("Escape");
  assert.equal(mock.active(), mock.$("#right-pane"), "a hidden card can't keep the keyboard");
});

/** The tags' touch handling over one tag, at `TAG`, and what it did to the page and the tag. */
function tagUnderFinger() {
  const TAG = [200, 100];
  const done = [], classes = new Set();
  /** A target that is in nothing a selector names, and one that is in the open card. */
  const under = { closest: () => null };
  const card = { closest: selector => (selector === ".xray-card" ? card : null) };
  const tag = { closest: () => null, focus: () => done.push("focus"), click: () => done.push("click") };
  const layer = { classList: { toggle: (name, on) => (on ? classes.add(name) : classes.delete(name)) } };
  const touch = createTagTouch({ layer, tagAt: (x, y) => (x === TAG[0] && y === TAG[1] ? tag : null) });
  const event = (points, target) => {
    const touches = points.map(([clientX, clientY]) => ({ clientX, clientY }));
    return { target, touches, changedTouches: touches, cancelable: true, preventDefault: () => done.push("no click under") };
  };
  return {
    TAG, card, tag, done,
    pointer: pointerType => touch.pointer({ pointerType }),
    seeThrough: () => classes.has("see-through"),
    /** A finger down at the first point, over `target`, through the others and up at the last. */
    finger(points, target = under) {
      touch.press(event([points[0]], target));
      for (const point of points.slice(1)) touch.move(event([point], target));
      touch.release(event([points.at(-1)], target));
    },
    press: points => touch.press(event(points, under)),
    release: point => touch.release(event([point], under))
  };
}

test("a finger goes through X-ray's tags, to scroll what's under them, and a mouse doesn't", () => {
  const tags = tagUnderFinger();
  tags.pointer("touch");
  assert.ok(tags.seeThrough());
  tags.pointer("mouse");
  assert.ok(!tags.seeThrough());
  // A pen on a computer sends no touches, so nothing would hear its press on a tag it went through.
  tags.pointer("pen");
  assert.ok(!tags.seeThrough());
  assert.match(page("immersive.css"), /\n\.xray-tags\.see-through \.xray-tag \{ pointer-events: none; \}/);
});

test("a tap on a tag opens it, and a swipe from it, or another finger, doesn't", () => {
  const tags = tagUnderFinger();
  const [x, y] = tags.TAG;
  tags.pointer("touch");
  tags.finger([[x, y], [x + 2, y + 3]]);
  assert.deepEqual(tags.done, ["no click under", "focus", "click"]);
  tags.done.length = 0;

  tags.finger([[x, y], [x, y - 40], [x, y - 90]]);
  tags.finger([[x, y], [x, y - 40], [x, y]]);
  tags.press([tags.TAG, [20, 20]]);
  tags.release(tags.TAG);
  // The open card lies over the tags, and has its own taps.
  tags.finger([tags.TAG], tags.card);
  assert.deepEqual(tags.done, []);
});

test("the first finger after a mouse lands on the tag itself, and still opens it", () => {
  // The tags let it through only from now, so the click would go to what's under.
  const tags = tagUnderFinger();
  tags.pointer("mouse");
  tags.pointer("touch");
  tags.finger([tags.TAG], tags.tag);
  assert.deepEqual(tags.done, ["no click under", "focus", "click"]);
});

test("a mouse's tags leave a touch to them", () => {
  const tags = tagUnderFinger();
  tags.pointer("mouse");
  tags.finger([tags.TAG]);
  assert.deepEqual(tags.done, []);
});

test("in the page, a finger's tap over a tag reaches the tag", async () => {
  const mock = await mountConcept({ width: 1180 });
  mock.click("#xray-fab");
  const under = mock.$("#right-body");
  const finger = [{ clientX: 500, clientY: 400 }];
  mock.fire(under, "pointerdown", { pointerType: "touch" });
  assert.ok(mock.$("#xray-tags").classList.contains("see-through"));
  mock.fire(under, "touchstart", { touches: finger, changedTouches: finger, cancelable: true });
  const end = mock.fire(under, "touchend", { touches: [], changedTouches: finger, cancelable: true });
  assert.ok(end.defaultPrevented);
  assert.ok(mock.active().classList.contains("xray-tag"));
});

/** A phone, or a wider touch screen, with the X-Ray button where only it can be hit. */
async function touchScreen(width) {
  const mock = await mountConcept({ width });
  const box = { left: 300, top: 700, right: 368, bottom: 748 };
  const away = { left: 0, top: 0, right: 0, bottom: 0 };
  mock.$("#xray-fab").getBoundingClientRect = () => box;
  mock.$("#xray-wipe-grip").getBoundingClientRect = () => away;
  /** A finger from the button to `x`, and whether the page kept the lift from making a click. */
  const slide = x => {
    const at = clientX => ({ clientX, clientY: 720 });
    const on = mock.$("#xray-fab");
    mock.fire(on, "touchstart", { touches: [at(334)], changedTouches: [at(334)], cancelable: true });
    mock.fire(on, "touchmove", { touches: [at(x)], changedTouches: [at(x)], cancelable: true });
    return mock.fire(on, "touchend", { touches: [], changedTouches: [at(x)], cancelable: true }).defaultPrevented;
  };
  return { mock, slide };
}

test("on a phone, the X-Ray button slides to wipe X-ray across, and still taps", async () => {
  const { mock, slide } = await touchScreen(375);
  assert.equal(slide(334), false, "a tap is the button's");
  assert.equal(slide(150), true);
  assert.equal(mock.root().style["--wipe"], "40%");
});

test("on a wider touch screen, the handle is still its own", async () => {
  const { mock, slide } = await touchScreen(844);
  slide(150);
  assert.ok(!mock.root().hasAttribute("data-wipe"));
});

test("on a phone, one button does both, at the end of the function keys, over nothing else", () => {
  const css = page("immersive.css");
  const [, phone] = css.match(/@media \(max-width: 779px\) and \(pointer: coarse\) \{\n([\s\S]*?)\n\}/);
  assert.match(phone, /\.wipe-grip \{ display: none; \}/);
  const rule = selector => phone.match(new RegExp(`(?:^|\\n)  ${selector} \\{([^}]*)\\}`))[1];
  const px = (body, name) => Number(body.match(new RegExp(`(?:^|[ ;])${name}: (?:calc\\(var\\(--desk-[xy]\\) \\+ )?(\\d+)px`))[1]);
  const button = rule("\\.xray-fab"), bar = rule("\\.fkey-bar");
  assert.ok(px(button, "width") >= 44 && px(button, "height") >= 44, "large enough for a thumb");
  assert.ok(px(bar, "padding-right") >= px(button, "width") + px(button, "right"), "the keys stop short of it");
  assert.ok(px(bar, "height") >= px(button, "height") + px(button, "bottom"), "it stays within the bar");
});

test("iOS Safari leaves the sizes of the text as set, and zooming to the visitor", () => {
  // Unset, it enlarges the text of a block with lines wider than the screen, as a preview of a file has.
  assert.match(page("immersive.css"), /\nhtml \{ -webkit-text-size-adjust: 100%; text-size-adjust: 100%; \}/);
  // 100% and not none, and nothing in the page's viewport that would hold a pinch back.
  assert.doesNotMatch(page("index.html"), /maximum-scale|user-scalable/);
});
