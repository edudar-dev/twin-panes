// The concept's second panel, which lists a folder of the same disk as the first.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { HOME, SECOND_FOLDER } from "./public/immersive/disk.js";

const settled = () => new Promise(setImmediate);
const header = page => page.$("#right-header").textContent;
const toasts = page => page.$("#toast-container").textContent;

/** A wide mock in Dual Dir, or a phone's if `width` says so, with `name` picked in the left panel. */
async function dual(name = "README.md", { width } = {}) {
  const page = await mountConcept({ width });
  page.click("#btn-hero-dual");
  if (width) page.click("#mob-tab-files");
  page.click(page.row("left", name));
  return page;
}

/** Runs a command by its key and lets it finish. */
async function press(page, key) {
  page.key(key);
  await settled();
}

test("the second panel lists a folder of the disk, and there are no Mac apps", async () => {
  const page = await dual();
  assert.ok(header(page).includes(`${HOME}/${SECOND_FOLDER}`));
  assert.deepEqual(page.names("right"), ["..", "Guide.md", "Planned features.md"]);
  page.click(page.row("right", ".."));
  page.fire(page.row("right", ".."), "dblclick");
  assert.ok(page.names("right").includes("Install"), "it can go anywhere on the disk");
  assert.doesNotMatch(page.$(".app-shell").textContent, /Safari|Terminal\.app|Xcode\.app|Utilities/);
});

test("a phone has tabs for the files and the preview only, and sees a copy in the second panel", async () => {
  const page = await dual("README.md", { width: 375 });
  assert.deepEqual(page.$$("[role=\"tab\"]").map(tab => tab.id), ["mob-tab-files", "mob-tab-right"]);
  await press(page, "F5");
  assert.equal(page.$("body").classList.contains("mob-show-right"), true);
  assert.equal(page.$("#mob-tab-right").getAttribute("aria-selected"), "true");
  assert.equal(page.selected("right"), "README.md", "the copy");
  assert.match(toasts(page), /Copied "README\.md" → .*What's next/);
});

test("opening a file in the second panel shows that file, not the other panel's", async () => {
  for (const width of [undefined, 375]) {
    for (const [open, shows] of [["dblclick", /MarkdownPreviewView·Planned features\.md/], ["F3", /MarkdownPreviewView·Planned features\.md/], ["F4", /TextEditKit·Planned features\.md/]]) {
      const page = await dual("README.md", { width });
      const row = page.row("right", "Planned features.md");
      page.click(row);
      page.row("right", "Planned features.md").focus();
      if (open === "dblclick") page.fire(page.row("right", "Planned features.md"), "dblclick");
      else page.key(open);
      assert.match(header(page), shows, `${open} at ${width ?? "full width"}`);
      assert.equal(page.selected("left"), "Planned features.md");
    }
  }
});

test("copying a file into its own folder asks as the app does, and Keep Both makes another", async () => {
  const page = await dual("README.md");
  page.fire(page.row("right", ".."), "dblclick");
  page.click(page.row("left", "README.md"));
  await press(page, "F5");
  assert.equal(page.$("#conflict-title").textContent, "You’re putting “README.md” where it already is.");
  assert.equal(page.$("#conflict-detail").textContent, "Keep Both makes a copy beside it.");
  assert.deepEqual(page.$$("#conflict-choices [data-choice]").filter(button => !button.hidden).map(button => button.dataset.choice),
    ["skip", "keepBoth", "stop"]);
  page.click("#conflict-choices [data-choice=\"keepBoth\"]");
  await settled();
  assert.deepEqual(page.names("left").filter(name => name.startsWith("README")), ["README 2.md", "README.md"]);
});

test("a folder can't be copied or moved into itself", async () => {
  for (const [key, verb] of [["F5", "copied"], ["F6", "moved"]]) {
    const page = await dual();
    page.fire(page.row("right", ".."), "dblclick");
    page.fire(page.row("right", "Editing"), "dblclick");
    page.click(page.row("left", "Editing"));
    const inside = page.names("right");
    await press(page, key);
    assert.match(toasts(page), new RegExp(`“Editing” can’t be ${verb} into itself\\.`));
    assert.deepEqual(page.names("right"), inside);
    assert.ok(page.row("left", "Editing"));
  }
});

test("a panel whose folder the other one moves away lists the folder above it", async () => {
  const page = await dual(SECOND_FOLDER);
  await press(page, "F8");
  assert.equal(page.row("left", SECOND_FOLDER), undefined);
  assert.ok(page.names("right").includes("README.md"));
  assert.ok(header(page).includes(HOME) && !header(page).includes(SECOND_FOLDER));
});

/** A wide mock with both panels in Editing, and the same file picked in each, the left one last. */
async function bothOn(name) {
  const page = await dual();
  page.fire(page.row("right", ".."), "dblclick");
  page.fire(page.row("right", "Editing"), "dblclick");
  page.fire(page.row("left", "Editing"), "dblclick");
  page.click(page.row("right", name));
  page.click(page.row("left", name));
  return page;
}

test("a row one panel takes away leaves the other with its cursor on a row that is there", async () => {
  const takes = {
    trash: async page => press(page, "F8"),
    rename: async page => {
      page.key("F2");
      page.$("#prompt-input").value = "Field Notes.md";
      page.fire(page.$("#prompt-form"), "submit");
      await settled();
    },
    "move onto itself": async page => {
      await press(page, "F6");
      page.click("#conflict-choices [data-choice=\"keepBoth\"]");
      await settled();
    }
  };
  for (const [how, take] of Object.entries(takes)) {
    const page = await bothOn("Trail Notes.md");
    await take(page);
    assert.equal(page.row("right", "Trail Notes.md"), undefined, how);
    for (const side of ["left", "right"]) assert.ok(page.selected(side), `${how}, ${side}`);
  }
});
