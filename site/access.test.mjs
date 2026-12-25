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

test("a file list is a grid whose selected row holds the keyboard", async () => {
  const page = await opened();
  assert.equal(page.$("#left-tbody").closest("table").getAttribute("role"), "grid");
  assert.match(page.$("#left-tbody").closest("table").getAttribute("aria-label"), /^Left panel: ~\/twin-panes/);
  const stops = () => page.$$("#left-tbody tr").filter(row => row.tabIndex === 0);
  assert.deepEqual(stops().map(row => [row.dataset.name, row.getAttribute("aria-selected")]), [["README.md", "true"]]);

  page.key("ArrowDown");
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
