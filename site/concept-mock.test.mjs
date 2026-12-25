// The concept's mock, driven as a visitor drives it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";

test("the mock opens on the README, and Return opens a folder on its guide", async () => {
  const page = await mountConcept();
  assert.equal(page.selected("left"), "README.md");
  assert.match(page.$("#right-header").textContent, /README\.md/);
  page.click(page.row("left", "Editing"));
  page.key("Enter");
  assert.equal(page.selected("left"), "Guide.md");
  assert.match(page.$("#right-body").textContent, /F4 opens a file in an editor/);
});
