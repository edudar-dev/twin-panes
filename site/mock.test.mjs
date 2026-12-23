// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountMock } from "./dom-stub.mjs";
import { esc, PRETTY, markdownView } from "./public/formats.js";

const HOSTILE = `<img src=x onerror="alert(1)">`;

test("text shown as markup is escaped", () => {
  const markdown = ["", "# ", "- ", "> ", "```\n", "|a|\n|-|\n|"].map(before => markdownView(before + HOSTILE, "Split", "text", "label"));
  for (const output of [esc(HOSTILE), PRETTY.json(JSON.stringify({ a: HOSTILE })), PRETTY.yaml("a: " + HOSTILE), PRETTY.csv("a\n" + HOSTILE), ...markdown]) {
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

test("Edit in Quick View goes to a file already open in the other panel", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Room Service.json");
  mock.key("F4"); // The editor opens in the right panel.
  mock.click({ act: "tab", panel: "1", k: "1" }, 1);
  mock.click({ act: "favorite", i: "1" }); // The same folder, on the right.
  mock.clickRow(1, "Room Service.json");
  mock.key("F3"); // Quick View opens in the left panel.
  mock.click({ act: "edit" }, 0);
  assert.match(mock.view(1), /id="mock-text"/);
  assert.ok(rows(mock, 0).includes("Room Service.json"), "the left panel shows its folder again");
});

test("the first edit in Text mode can be undone and redone", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" });
  const original = mock.view(1);
  const area = mock.type("changed");
  area.matches = () => true;
  assert.match(mock.view(1), />changed<\/textarea>/);
  mock.key("z", { metaKey: true }, area);
  assert.equal(mock.view(1), original);
  mock.key("z", { metaKey: true, shiftKey: true }, area);
  assert.match(mock.view(1), />changed<\/textarea>/);
});

/** Opens a file from the left panel in the right one, replaces its text and saves it. */
function editAndSave(mock, name, text) {
  mock.clickRow(0, name);
  mock.click({ act: "edit" });
  mock.type(text);
  mock.key("s", { metaKey: true });
}
/** Reopens a file from the left panel's folder after closing its editor. */
function reopened(mock, name) {
  mock.click({ act: "close", panel: "1", k: "2" }, 1);
  mock.clickRow(0, name);
  mock.click({ act: "edit" });
  return mock.view(1);
}

test("undoing a file operation keeps what was saved since", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Laundry Tickets.tsv");
  mock.key("F8");
  editAndSave(mock, "Lost and Found.json", "saved later");
  mock.clickRow(0, "Elevator Service Record.txt");
  mock.key("z", { metaKey: true });
  assert.ok(rows(mock, 0).includes("Laundry Tickets.tsv"));
  assert.match(reopened(mock, "Lost and Found.json"), />saved later</);
});

test("an open file can be saved after it is renamed", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" });
  mock.click({ act: "sort", panel: "0", key: "name" }, 0);
  mock.click({ act: "sort", panel: "0", key: "name" }, 0);
  mock.key("F2");
  await mock.answer("Rename", "Found.json");
  mock.click({ act: "tab", panel: "1", k: "2" }, 1);
  mock.type("after the rename");
  mock.key("s", { metaKey: true });
  assert.equal(mock.said(), "Saved “Found.json”.");
  assert.match(mock.tabs(1), /Found\.json/);
});

test("a file in the Trash is not silently dropped on save", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" });
  mock.click({ act: "sort", panel: "0", key: "name" }, 0);
  mock.click({ act: "sort", panel: "0", key: "name" }, 0);
  mock.key("F8");
  mock.click({ act: "tab", panel: "1", k: "2" }, 1);
  mock.type("unsaved");
  mock.click({ act: "close", panel: "1", k: "2" }, 1);
  await mock.answer("Save");
  assert.match(mock.view(1), />unsaved</);
  assert.equal(mock.said(), "“Lost and Found.json” is no longer on the disk, so it wasn’t saved.");
});

test("the keys for permanent deletion don't move files to the Trash", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.key("Backspace", { metaKey: true, altKey: true });
  assert.ok(rows(mock, 0).includes("Lost and Found.json"));
});

test("undoing past a save in Hex leaves the tab with unsaved changes", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" });
  mock.click({ act: "editor-mode", v: "Hex" });
  mock.key("a");
  mock.key("a");
  mock.key("s", { metaKey: true });
  mock.key("z", { metaKey: true });
  assert.match(mock.tabs(1), /● Lost and Found/);
  mock.key("z", { metaKey: true, shiftKey: true });
  assert.doesNotMatch(mock.tabs(1), /●/);
});

test("screen readers are told which row is current", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  const id = mock.root.getAttribute("aria-activedescendant");
  assert.match(mock.view(0), new RegExp(`id="${id}"[^>]*data-row="Lost and Found\\.json"`));
});

test("undo puts the earlier text back into a text area that was typed in", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" });
  mock.type("a");
  const area = mock.type("ab");
  area.matches = () => true;
  mock.key("z", { metaKey: true }, area);
  assert.equal(area.value, "a");
});

test("typing in the right of two editors stays in the right one", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" }); // Opens in the right panel.
  mock.area(1).focus();
  mock.type("typed on the right");
  assert.equal(document.activeElement, mock.area(1));
});

test("the find field searches its own panel after a click in the other one", async () => {
  const mock = await mountMock();
  mock.clickRow(0, "Lost and Found.json");
  mock.click({ act: "edit" }); // Opens in the right panel.
  mock.key("f", { metaKey: true });
  mock.clickRow(0, "Room Service.json");
  const field = Object.assign(mock.$(`.panel[data-i="1"] #mock-find`), { value: "a" });
  field.closest = () => ({ dataset: { i: "1" } });
  mock.root.fire("focusin", { target: field });
  mock.root.fire("input", { target: field });
  assert.match(mock.view(1), /1 of \d+/);
});
