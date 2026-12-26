// What X-ray shows of a file on disk: in a list's row, and beside the window where there's room.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { cellsOnDisk, dumpHtml, recordOf } from "./public/concept/records.js";

const plain = html => html.replace(/<[^>]+>/g, "");
const file = { name: "a.md", type: "file", uti: "net.daringfireball.markdown", perms: "-rw-r--r--", modified: "Dec 23 17:10", content: "x".repeat(1500) };
const folder = { name: "Hex", type: "dir", uti: "public.folder", perms: "drwxr-xr-x", modified: "Dec 23 17:10", children: [file, file] };

test("a row's cells are its name's bytes, its type and its size in hex", () => {
  assert.deepEqual(cellsOnDisk(file).map(plain), ["61 2e 6d 64", "net.daringfireball.markdown", "0x5DC"]);
  assert.equal(cellsOnDisk(folder)[2], "", "a folder shows no size");
  assert.equal(cellsOnDisk({ ...file, name: "a.swift", uti: "TextEditKit" })[1], "public.swift-source");
});

test("a record has what the row has no room for", () => {
  assert.equal(recordOf(file), "-rw-r--r-- · net.daringfireball.markdown · Dec 23 17:10 · 1,500 bytes");
  assert.equal(recordOf(folder), "drwxr-xr-x · public.folder · Dec 23 17:10 · 2 items");
});

test("a dump's lines fit the room, each after its own offset", () => {
  const LETTERS = 31;
  const lines = plain(dumpHtml(new Uint8Array(100), 0x400, { letters: LETTERS, lines: 3 })).split("\n");
  assert.deepEqual(lines.map(line => line.slice(0, 5)), ["00400", "00408", "00410"]);
  assert.ok(lines.every(line => line.length <= LETTERS));
  assert.equal(plain(dumpHtml(new Uint8Array(9), 0, { letters: LETTERS, lines: 3 })).split("\n").length, 2);
});

/** The page in X-ray in a window `width` wide, of which the mock's own takes 1000 from the left. */
async function inXRay(width) {
  const page = await mountConcept({ width });
  Object.assign(globalThis, { requestAnimationFrame: run => run(), getComputedStyle: () => ({}), matchMedia: () => ({ matches: false }) });
  page.click("#xray-toggle");
  /** The page's observers, which the tests' DOM doesn't run, hear of each change. */
  const show = mode => {
    page.click(`[data-mode="${mode}"]`);
    page.resize(page.$("#right-pane"), 1000);
    return page.$("#xray-overflow .right")?.textContent ?? null;
  };
  return { page, show };
}

test("the right panel goes on beside the window: a page's blocks, a file after Hex, a list's records", async () => {
  const { page, show } = await inXRay(1300);
  assert.match(show("preview"), /00000 {2}23 20 45/, "the README's own first bytes");
  assert.equal(page.$$("#xray-overflow pre").length, page.$$("#preview-scroll .source-block").length);
  assert.match(show("hex"), /^00400 /);
  assert.match(show("dual"), /-rw-r--r-- · net\.daringfireball\.markdown/);
});

test("without room beside the window, nothing goes there", async () => {
  const { show } = await inXRay(1100);
  assert.equal(show("dual"), null);
});
