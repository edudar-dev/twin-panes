// The concept's mock by keyboard alone, and what it tells a screen reader.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";

const settled = () => new Promise(setImmediate);
const rowName = page => page.active().dataset.name;

async function opened(options) {
  const page = await mountConcept(options);
  page.row("left", page.selected("left")).focus();
  return page;
}

test("Tab goes into a locked X-ray by its first tag", async () => {
  const page = await opened();
  page.click("#xray-toggle");
  page.row("left", "README.md").focus();
  page.key("Tab");
  assert.equal(page.active(), page.$("#xray-tags button"));
});

test("a file list is a grid whose selected row holds the keyboard", async () => {
  const page = await opened();
  assert.equal(page.$("#left-tbody").closest("table").getAttribute("role"), "grid");
  assert.match(page.$("#left-tbody").closest("table").getAttribute("aria-label"), /^Left panel: ~\/twin-panes/);
  const stops = () => page.$$("#left-tbody tr").filter(row => row.tabIndex === 0);
  assert.deepEqual(stops().map(row => [row.dataset.name, row.getAttribute("aria-selected")]), [["README.md", "true"]]);

  page.key("ArrowUp"); // The README is the last row, below the folders.
  assert.equal(rowName(page), page.selected("left"));
  assert.notEqual(rowName(page), "README.md");
  page.click(page.row("left", "Editing"));
  assert.equal(rowName(page), "Editing", "the list is drawn again under the focus");
  page.key("Enter");
  assert.equal(rowName(page), "Guide.md", "and so is the folder's");
  page.key("Backspace");
  assert.equal(rowName(page), "README.md", "and the one above, again");
});

test("Tab switches panels forward and Shift-Tab back, and no other Tab is taken", async () => {
  const page = await opened();
  assert.ok(page.key("Tab").defaultPrevented);
  assert.equal(page.active().id, "right-pane");
  assert.equal(page.key("Tab").defaultPrevented, false, "the right panel lets Tab go on through the page");
  assert.ok(page.key("Tab", { shiftKey: true }).defaultPrevented);
  assert.equal(rowName(page), "README.md");
  assert.equal(page.key("Tab", { shiftKey: true }).defaultPrevented, false, "and the left one lets Shift-Tab");
  for (const control of ["#left-breadcrumbs button", "#preview-scroll", "#divider", "#fk-f5"]) {
    page.$(control).focus();
    assert.equal(page.key("Tab").defaultPrevented, false, control);
  }
  const narrow = await opened({ width: 375 });
  assert.equal(narrow.key("Tab").defaultPrevented, false, "one panel shows, so there's no other to go to");
});

test("Tab's order runs through the panels and then the divider between them", async () => {
  const page = await mountConcept();
  const order = page.$("#workspace").children.map(child => child.id);
  assert.deepEqual(order, ["left-pane", "right-pane", "divider"]);
});

test("the file the right panel shows can be scrolled from the keyboard", async () => {
  const page = await opened();
  page.key("Tab");
  assert.equal(page.$("#preview-scroll").getAttribute("tabindex"), "0");
  assert.equal(page.$("#preview-scroll").getAttribute("aria-label"), "README.md");
  page.key("ArrowDown");
  page.key("ArrowDown");
  assert.equal(page.$("#preview-scroll").scrollTop, 80);
  assert.equal(page.selected("left"), "README.md", "the list stays where it was");
});

test("the hex view is a grid of bytes that the arrows walk", async () => {
  const page = await opened();
  page.click("[data-mode=\"hex\"]");
  const grid = page.$("#hex-grid");
  assert.equal(grid.getAttribute("role"), "grid");
  assert.equal(grid.getAttribute("aria-label"), "Bytes of README.md");
  assert.ok(page.$$("#hex-grid .hex-ascii").every(column => column.getAttribute("aria-hidden") === "true"));
  const cursor = () => page.$$("#hex-grid [role=\"gridcell\"]").findIndex(cell => cell.tabIndex === 0);
  assert.equal(cursor(), 0);
  page.$("#hex-grid [role=\"gridcell\"]").focus();
  page.key("ArrowRight");
  page.key("ArrowDown");
  assert.ok(cursor() > 1, "a row down and a byte along");
  assert.equal(page.active().getAttribute("aria-selected"), "true");
  assert.equal(Number(page.active().dataset.idx), cursor());
  page.key("Home");
  assert.equal(cursor(), 0);
  assert.equal(page.selected("left"), "README.md", "the list stays where it was");
});

test("a finished copy is announced", async () => {
  const page = await opened();
  page.click(page.row("left", "Editing"));
  page.key("F5");
  await settled();
  assert.equal(page.$("#announce").getAttribute("role"), "status");
  assert.match(page.$("#announce").textContent, /Editing/);
});

test("a file in the Trash is announced with its way back, which ⌘Z takes once", async () => {
  const page = await opened();
  page.key("F8");
  assert.equal(page.$("#announce").textContent, "Moved \"README.md\" to Trash. Press ⌘Z to undo.");
  assert.equal(page.row("left", "README.md"), undefined);
  assert.ok(page.key("z", { metaKey: true }).defaultPrevented);
  assert.equal(page.$("#announce").textContent, "Restored \"README.md\"");
  assert.ok(page.row("left", "README.md"));
  assert.equal(page.key("z", { metaKey: true }).defaultPrevented, false);
});

test("nothing behind a dialog can be reached, and closing it gives the keyboard back", async () => {
  const page = await opened();
  const behind = () => page.$(".app-shell").inert;
  page.key("F7");
  assert.deepEqual(behind(), true);
  assert.equal(page.active().id, "prompt-input");
  assert.equal(page.active().getAttribute("aria-labelledby"), "prompt-title");
  page.key("Escape");
  assert.deepEqual(behind(), false);
  assert.equal(rowName(page), "README.md");
  assert.ok(page.$$(".modal-backdrop").every(modal => !modal.closest(".app-shell")));
});

test("the mode buttons and a phone's tabs say which is on", async () => {
  const page = await mountConcept();
  const pressed = () => page.$$("[data-mode]").filter(button => button.getAttribute("aria-pressed") === "true").map(button => button.dataset.mode);
  assert.deepEqual(pressed(), ["preview"]);
  page.click("[data-mode=\"dual\"]");
  assert.deepEqual(pressed(), ["dual"]);

  const phone = await mountConcept({ width: 375 });
  const chosen = () => phone.$$("[role=\"tab\"]").filter(tab => tab.getAttribute("aria-selected") === "true").map(tab => tab.id);
  assert.equal(phone.$("#mob-tab-files").closest("[role=\"tablist\"]").getAttribute("aria-label"), "Panels");
  assert.deepEqual(chosen(), ["mob-tab-right"], "a phone opens on the README");
  phone.$("#mob-tab-right").focus();
  phone.key("ArrowLeft");
  assert.deepEqual([chosen(), phone.active().id], [["mob-tab-files"], "mob-tab-files"]);
  phone.key("ArrowLeft");
  assert.deepEqual(chosen(), ["mob-tab-right"], "the arrows go round");
});

test("each message's Undo puts back its own file, and ⌘Z the latest still gone", async () => {
  const page = await opened();
  page.key("F8");
  const second = page.selected("left");
  page.key("F8");
  page.click("#toast-container button");
  assert.ok(page.row("left", "README.md"), "the first message's file");
  assert.equal(page.row("left", second), undefined);
  page.key("z", { metaKey: true });
  assert.ok(page.row("left", second));
});

test("on a narrow window the keyboard goes with the panel that comes into view", async () => {
  const page = await opened({ width: 640 });
  page.click("#mob-tab-files");
  page.click(page.row("left", "Editing"), { detail: 0 });
  page.row("left", "Editing")?.focus();
  page.key("Enter");
  assert.ok(page.$("#right-pane").contains(page.active()), "the guide is what shows");
  const shown = page.selected("left");
  page.key("ArrowDown");
  assert.equal(page.selected("left"), shown, "the arrows scroll it");
  assert.ok(page.$("#preview-scroll").scrollTop > 0);
});

test("the arrows do nothing in the hex view of an empty file", async () => {
  const page = await opened();
  page.key("F4");
  page.$("#edit-textarea").value = "";
  page.fire(page.$("#edit-textarea"), "input");
  page.click("[data-mode=\"hex\"]");
  page.$("#right-pane").focus();
  assert.equal(page.key("ArrowDown").defaultPrevented, false);
});

test("Undo pressed from the keyboard gives the keyboard back to the list", async () => {
  const page = await opened();
  page.key("F8");
  page.$("#toast-container button").focus();
  page.click("#toast-container button", { detail: 0 });
  assert.equal(rowName(page), "README.md");
});

test("a key acts on the row that has the focus, selected or not, as a screen reader puts it", async () => {
  const page = await opened();
  page.row("left", "Editing").focus();
  page.key("Enter");
  assert.match(page.$("#left-breadcrumbs").textContent, /Editing$/);
});

test("on a narrow window the commands act on the panel in sight", async () => {
  const page = await opened({ width: 375, hash: "#file-work" });
  page.click("#mob-tab-files");
  page.click(page.row("left", "Shelf List.txt"));
  page.key("F5");
  await settled();
  page.click("#mob-tab-files");
  page.key("F5");
  await settled();
  assert.match(page.$("#conflict-title").textContent, /What's next/, "it's copied there again");
  page.key("Escape");
  page.click("#mob-tab-files");
  page.key("F8");
  assert.equal(page.row("left", "Shelf List.txt"), undefined);
  assert.ok(page.row("right", "Shelf List.txt"), "the other panel keeps its copy");
});

test("the page takes no keyboard from one that holds it out of reach, until it is shown", async () => {
  const frameElement = { inert: true }, page = await mountConcept({ frameElement });
  assert.equal(page.active(), document.body);
  frameElement.inert = false;
  page.fire(window, "focus");
  assert.equal(page.active(), page.row("left", "README.md"));
  // Coming back to the browser's window leaves the focus where the visitor had it.
  page.$("#divider").focus();
  page.fire(window, "focus");
  assert.equal(page.active(), page.$("#divider"));
});
