// The concept's mock, driven as a visitor drives it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";

const settled = () => new Promise(setImmediate);
const header = page => page.$("#right-header").textContent;
/** The size a row shows; what X-ray has in its place comes after it. */
const size = (page, side, name) => page.row(side, name)?.querySelector(".col-size").childNodes[0].text;

/** The mock with `name` selected in the folder that the address `folder` names. */
async function selecting(name, folder = "") {
  const page = await mountConcept({ hash: folder });
  page.click(page.row("left", name));
  return page;
}

test("the mock opens on the README, and Return opens a folder on its guide", async () => {
  const page = await mountConcept();
  assert.equal(page.selected("left"), "README.md");
  assert.match(header(page), /README\.md/);
  page.click(page.row("left", "Editing"));
  page.key("Enter");
  assert.equal(page.selected("left"), "Guide.md");
  assert.match(page.$("#right-body").textContent, /F4 opens a file in an editor/);
});

test("the top level lists folders first, then files, each alphabetically", async () => {
  const page = await mountConcept();
  assert.deepEqual(page.names("left"), [
    "Editing", "File work", "Hex", "Install", "Quick View", "Themes and settings", "Under the hood", "What's next",
    "README.md"
  ]);
});

test("F8 and F6 select the row that takes the removed one's place", async () => {
  for (const key of ["F8", "F6"]) {
    for (const [name, next] of [["File work", "Hex"], ["Editing", "File work"], ["README.md", "What's next"]]) {
      const page = await selecting(name);
      page.key(key);
      await settled();
      assert.equal(page.selected("left"), next, `${key} on ${name}`);
    }
  }
});

test("without the README, the top level opens on its first row", async () => {
  const page = await selecting("README.md");
  page.key("F8");
  page.click(page.row("left", "Hex"));
  page.key("Enter");
  page.key("Backspace");
  assert.equal(page.selected("left"), "Editing");
});

test("F5 copies the selected file to the other panel", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  page.key("F5");
  await settled();
  assert.ok(page.row("left", "Shelf List.txt"));
  assert.ok(page.row("right", "Shelf List.txt"));
});

test("F6 moves it there", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  page.key("F6");
  await settled();
  assert.equal(page.row("left", "Shelf List.txt"), undefined);
  assert.ok(page.row("right", "Shelf List.txt"));
});

test("F2 renames it, unless the name is taken", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  const rename = name => {
    page.key("F2");
    page.$("#prompt-input").value = name;
    page.fire(page.$("#prompt-form"), "submit");
  };
  rename("Guide.md");
  assert.match(page.$("#announce").textContent, /already exists/);
  page.key("Escape");
  rename("Shelves.txt");
  assert.equal(page.selected("left"), "Shelves.txt");
  assert.equal(page.row("left", "Shelf List.txt"), undefined);
});

test("F8 trashes it, and Undo puts it back", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  page.key("F8");
  assert.equal(page.row("left", "Shelf List.txt"), undefined);
  page.click("#toast-container button");
  assert.equal(page.selected("left"), "Shelf List.txt");
  assert.equal(page.$("#toast-container button"), null);
});

test("F4 edits a file, and what is typed stays", async () => {
  const page = await selecting("Trail Notes.md", "#editing");
  const before = size(page, "left", "Trail Notes.md");
  page.key("F4");
  const editor = page.$("#edit-textarea");
  editor.value = "# Ridge\n\nSnow above the second cairn.\n";
  page.fire(editor, "input");
  assert.notEqual(size(page, "left", "Trail Notes.md"), before);
  page.click("#btn-back-preview");
  assert.match(page.$("#right-body").textContent, /Snow above the second cairn/);
});

/** Answers a name prompt with `name`. */
function create(page, name) {
  page.$("#prompt-input").value = name;
  page.fire(page.$("#prompt-form"), "submit");
}

test("⇧F4 and its button ask for a name, then open the new empty file in the editor", async () => {
  const ways = [page => page.key("F4", { shiftKey: true }), page => page.click("#fk-new-file")];
  for (const ask of ways) {
    const page = await selecting("Shelf List.txt", "#file-work");
    ask(page);
    assert.equal(page.$("#prompt-title").textContent, "New File (⇧F4)");
    assert.equal(page.$("#prompt-input").value, "untitled.txt");
    create(page, "Notes.txt");
    assert.equal(page.selected("left"), "Notes.txt");
    assert.equal(size(page, "left", "Notes.txt"), "0 B");
    assert.match(header(page), /TextEditKit.*Notes\.txt/);
    const editor = page.$("#edit-textarea");
    assert.equal(page.active(), editor);
    editor.value = "x\n";
    page.fire(editor, "input");
    assert.equal(size(page, "left", "Notes.txt"), "2 B");
  }
});

test("New File refuses a name that is taken, and the folder's own two names", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  const before = page.names("left");
  page.key("F4", { shiftKey: true });
  create(page, "guide.md");
  assert.match(page.$("#announce").textContent, /already exists/);
  create(page, "..");
  create(page, ".");
  assert.deepEqual(page.names("left"), before);
  page.key("Escape");
  assert.equal(page.$("#edit-textarea"), null);
});

for (const key of ["F7", "F2", "⇧F4"]) {
  for (const name of [".", ".."]) {
    test(`${key} refuses "${name}" and keeps the listing intact`, async () => {
      const page = await selecting("Shelf List.txt", "#file-work");
      const before = page.names("left");
      page.key(key === "⇧F4" ? "F4" : key, { shiftKey: key === "⇧F4" });
      create(page, name);
      assert.equal(page.$("#announce").textContent, `"${name}" can't be a file's name.`);
      assert.deepEqual(page.names("left"), before);
      assert.equal(page.selected("left"), "Shelf List.txt");
    });
  }
}

test("New File takes a name of any kind", async () => {
  for (const name of ["constructor", "a.constructor", "plain", "LOG.TXT"]) {
    const page = await selecting("Shelf List.txt", "#file-work");
    page.key("F4", { shiftKey: true });
    create(page, name);
    assert.equal(page.selected("left"), name, name);
    assert.ok(page.$("#edit-textarea"), name);
  }
});

test("with the second panel active, New File makes the file in its folder", async () => {
  const page = await selecting("Shelf List.txt", "#file-work");
  page.click("[data-mode=\"dual\"]");
  page.click(page.row("right", "Planned features.md"));
  page.key("F4", { shiftKey: true });
  create(page, "Ideas.md");
  // The editor follows the left panel, which goes to the file.
  assert.equal(page.selected("left"), "Ideas.md");
  assert.ok(page.names("left").includes("Planned features.md"));
  assert.match(header(page), /TextEditKit.*Ideas\.md/);
  assert.equal(page.active(), page.$("#edit-textarea"));
});

test("on a phone, Back from a new file's editor returns to the list, with the file selected", async () => {
  const page = await mountConcept({ width: 390, hash: "#file-work" });
  page.click("#mob-tab-files");
  const entries = page.entries();
  page.click("#fk-new-file");
  create(page, "Notes.txt");
  const shown = () => (page.$("body").classList.contains("mob-show-files") ? "files" : "right");
  assert.equal(shown(), "right");
  assert.ok(page.$("#edit-textarea"));
  assert.equal(page.entries(), entries + 1);
  page.back();
  assert.equal(shown(), "files");
  assert.equal(page.selected("left"), "Notes.txt");
});

test("the right panel switches between preview, hex, editor and a second folder", async () => {
  const page = await selecting("README.md");
  for (const [mode, shows] of [["hex", /HexView/], ["edit", /TextEditKit/], ["preview", /MarkdownPreviewView/]]) {
    page.click(`[data-mode="${mode}"]`);
    assert.match(header(page), shows, mode);
  }
  page.click("[data-mode=\"dual\"]");
  assert.ok(page.names("right").includes("Planned features.md"));
  page.click("[data-mode=\"preview\"]");
  assert.equal(page.$("#right-tbody"), null);
});

test("the hex view's rows hold sixteen bytes, or eight in a narrow panel", async () => {
  const page = await selecting("README.md");
  page.click("[data-mode=\"hex\"]");
  const perRow = () => page.$("#hex-grid [role=\"row\"]").querySelectorAll("[data-idx][role=\"gridcell\"]").length;
  assert.equal(perRow(), 16);
  page.resize(page.$("#right-body"), 400);
  assert.equal(perRow(), 8);
  page.resize(page.$("#right-body"), 900);
  assert.equal(perRow(), 16);
});

test("as its rows change, the hex view keeps its place and its byte", async () => {
  const page = await selecting("README.md");
  page.click("[data-mode=\"hex\"]");
  page.$("#hex-grid [role=\"gridcell\"]").focus();
  page.key("ArrowDown");
  page.key("ArrowRight");
  const byte = page.active().dataset.idx;
  const grid = () => page.$("#hex-grid");
  grid().scrollTop = grid().scrollHeight / 2;
  for (const width of [400, 900]) {
    page.resize(page.$("#right-body"), width);
    assert.equal(grid().scrollTop, grid().scrollHeight / 2, `${width}`);
    assert.equal(page.active().dataset.idx, byte, `${width}`);
    assert.ok(page.active().broughtIntoView, `${width}`);
  }
});

test("the X-Ray button goes into X-ray and back, and Escape leaves it too", async () => {
  const page = await mountConcept();
  const state = () => [page.root().dataset.xray, page.$("#xray-toggle").getAttribute("aria-pressed"), page.$("#xray-status").textContent];
  page.click("#xray-toggle");
  assert.deepEqual(state(), ["locked", "true", "X-ray locked"]);
  page.click("#xray-toggle");
  assert.deepEqual(state(), ["off", "false", "X-ray unlocked"]);
  page.click("#xray-toggle");
  page.key("Escape");
  assert.deepEqual(state(), ["off", "false", "X-ray unlocked"]);
});

test("a double tap of Option locks X-ray and another tap unlocks it", async () => {
  const page = await mountConcept();
  let at = 0;
  const tap = () => {
    page.key("Alt", { altKey: true, timeStamp: at += 50 });
    page.keyup("Alt", { timeStamp: at += 50 });
  };
  tap();
  assert.notEqual(page.root().dataset.xray, "locked");
  tap();
  assert.equal(page.root().dataset.xray, "locked");
  at += 1000;
  tap();
  assert.equal(page.root().dataset.xray, "off");
});

test("less motion stops whatever slides or grows", () => {
  const css = readFileSync(new URL("./public/concept/concept.css", import.meta.url), "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  const still = [...css.matchAll(/@media \(prefers-reduced-motion: reduce\) \{\s*([^{}]+)\{ transition: none; \}/g)]
    .flatMap(([, selectors]) => selectors.split(",").map(selector => selector.trim()));
  const moving = [...css.matchAll(/([^{}]+)\{[^{}]*?transition:[^;}]*\b(?:transform|translate|width|height|top|left)\b[^{}]*\}/g)]
    .map(([, selector]) => selector.trim());
  assert.ok(moving.length >= 3);
  for (const selector of moving) assert.ok(still.includes(selector), selector);
});
