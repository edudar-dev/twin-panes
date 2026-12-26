// The copy of the window that the concept's wipe shows in X-ray's colors.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { createTwin } from "./public/immersive/twin.js";

/** An element with enough of the DOM for a copy of it. */
function element(children = [], more = {}) {
  const made = { children, scrollTop: 0, scrollLeft: 0, ...more };
  made.querySelectorAll = () => made.children.flatMap(child => [child, ...child.querySelectorAll()]);
  made.cloneNode = () => element(made.children.map(child => child.cloneNode()), "value" in made ? { value: "" } : {});
  return made;
}

function layer() {
  const held = [];
  return {
    held,
    append(node) {
      held.push(node);
      node.replaceWith = next => {
        held[held.indexOf(node)] = next;
        next.replaceWith = node.replaceWith;
        node = next;
      };
    },
    replaceChildren() { held.length = 0; }
  };
}

test("a copy stands where its element is scrolled to, with what is typed in it", () => {
  const list = element(), field = element([], { value: "typed" });
  list.scrollTop = 120;
  const source = element([element([list]), field]);
  const into = layer();
  createTwin(into).draw(source);
  const [copy] = into.held;
  const [, copiedList, copiedField] = copy.querySelectorAll();
  assert.equal(copiedList.scrollTop, 120);
  assert.equal(copiedField.value, "typed");
});

test("a copy follows its element's scrolls, and is drawn again in its place", () => {
  const list = element(), source = element([list]), other = element();
  const into = layer(), twin = createTwin(into);
  twin.draw(source);
  twin.draw(other);
  list.scrollTop = 40;
  list.scrollLeft = 8;
  twin.scrolled(list);
  const copied = () => into.held[0].querySelectorAll()[0];
  assert.deepEqual([copied().scrollTop, copied().scrollLeft], [40, 8]);
  twin.scrolled(element());
  list.scrollTop = 60;
  twin.draw(source);
  assert.equal(into.held.length, 2, "the copy takes its last one's place");
  assert.equal(copied().scrollTop, 60);
  twin.clear();
  assert.equal(into.held.length, 0);
  twin.draw(source);
  assert.equal(into.held.length, 1);
});

const page = name => readFileSync(new URL("./public/immersive/" + name, import.meta.url), "utf8");

test("X-ray's look reaches the copy as it does the page", () => {
  const css = page("immersive.css");
  for (const rule of [".swap-xray", ".xray-layer", ".banner-img"]) {
    assert.ok(css.includes(`[data-xray]:not([data-xray="off"]) ${rule}`), rule);
    assert.ok(!css.includes(`:root:not([data-xray="off"]) ${rule}`), rule);
  }
});
