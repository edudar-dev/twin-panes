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
