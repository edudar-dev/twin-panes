// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountMock } from "./dom-stub.mjs";
import { esc, PRETTY } from "./public/formats.js";

const HOSTILE = `<img src=x onerror="alert(1)">`;

test("text shown as markup is escaped", () => {
  for (const output of [esc(HOSTILE), PRETTY.json(JSON.stringify({ a: HOSTILE })), PRETTY.yaml("a: " + HOSTILE), PRETTY.csv("a\n" + HOSTILE)]) {
    assert.doesNotMatch(output, /<img/);
  }
});

test("a folder named like markup is listed as text", async () => {
  const mock = await mountMock();
  mock.key("F7");
  await mock.answer("Create", HOSTILE);
  assert.match(mock.view(0), /&#60;img/);
  assert.doesNotMatch(mock.view(0), /<img/);
});

/** Runs the mock's timed file operation to its end. */
const finish = t => t.mock.timers.tick(5000);
const rows = (mock, i) => [...mock.view(i).matchAll(/data-row="([^"]*)"/g)].map(match => match[1]);

test("Escape on a name conflict stops the copy, as in the app", async t => {
  t.mock.timers.enable({ apis: ["setInterval"] });
  const mock = await mountMock();
  // Put the same file in the destination first, so that the second copy conflicts.
  mock.clickRow(0, "Guest Ledger 1989.csv");
  mock.key("F5");
  await mock.answer("Copy", "/Volumes/Twin Peaks");
  finish(t);
  const before = rows(mock, 1);
  mock.key("F5");
  await mock.answer("Copy", "/Volumes/Twin Peaks");
  assert.match(mock.$(".sheets").innerHTML, /data-v="Stop"/);
  mock.key("Escape");
  await new Promise(setImmediate);
  finish(t);
  assert.deepEqual(rows(mock, 1), before);
});

test("the Activity popover keeps its buttons in place while an operation runs", async t => {
  t.mock.timers.enable({ apis: ["setInterval"] });
  const mock = await mountMock();
  mock.clickRow(0, "Guest Ledger 1989.csv");
  mock.key("F5");
  await mock.answer("Copy", "/Volumes/Twin Peaks");
  mock.click({ act: "activity" });
  const popover = mock.$(".popover"), writes = popover.writes;
  const id = popover.innerHTML.match(/data-progress="(\d+)"/)[1];
  t.mock.timers.tick(200);
  assert.equal(popover.writes, writes);
  assert.match(popover.querySelector(`[data-progress="${id}"]`).value + "", /^0\.\d+/);
});
