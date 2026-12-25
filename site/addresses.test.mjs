// The addresses of the concept's feature folders, and Back and Forward between them.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";
import { HOME, makeDisk } from "./public/concept/disk.js";
import { addressOf, placeAt } from "./public/concept/places.js";

const FOLDERS = makeDisk()[HOME].filter(item => item.type === "dir").map(item => item.name);
const settled = () => new Promise(setImmediate);

test("each feature folder and each file has an address, which leads back to it", () => {
  const disk = makeDisk();
  assert.deepEqual(FOLDERS.map(name => addressOf({ path: [HOME, name] })),
    ["file-work", "quick-view", "editing", "hex", "themes-and-settings", "under-the-hood", "install", "whats-next"]);
  for (const name of FOLDERS) assert.deepEqual(placeAt(disk, "#" + addressOf({ path: [HOME, name] })), { path: [HOME, name] });
  assert.deepEqual(placeAt(disk, "#editing/trail-notes-md"), { path: [HOME, "Editing"], name: "Trail Notes.md" });
  for (const top of ["", "#", "#readme"]) assert.deepEqual(placeAt(disk, top), { path: [HOME] }, top);
  for (const nowhere of ["#nowhere", "#editing/nothing", "#editing/trail-notes-md/deeper", "#%E0%A4%A"]) {
    assert.equal(placeAt(disk, nowhere), null, nowhere);
  }
});

test("a link to a feature folder opens it on its guide", async () => {
  for (const name of FOLDERS) {
    const page = await mountConcept({ hash: "#" + addressOf({ path: [HOME, name] }) });
    assert.equal(page.selected("left"), "Guide.md", name);
    assert.ok(page.$("#left-breadcrumbs").textContent.includes(name), name);
    assert.equal(page.entries(), 1, "opening the link adds nothing to the history");
  }
});

test("a link to a file selects it, and the address stays as it was shared", async () => {
  const page = await mountConcept({ hash: "#under-the-hood/twinpanes-entitlements" });
  assert.equal(page.selected("left"), "TwinPanes.entitlements");
  assert.equal(page.address(), "#under-the-hood/twinpanes-entitlements");
  assert.equal(page.entries(), 1);
});

test("Back and Forward move between the folders that were visited", async () => {
  const page = await mountConcept();
  assert.deepEqual([page.address(), page.selected("left")], ["", "README.md"]);
  page.click(page.row("left", "Editing"));
  page.key("Enter");
  assert.equal(page.address(), "#editing");
  page.click(page.row("left", "Trail Notes.md"));
  assert.equal(page.entries(), 2, "moving the cursor is no new place");
  page.click("#left-breadcrumbs button");
  page.click(page.row("left", "Hex"));
  page.key("Enter");
  assert.deepEqual([page.address(), page.entries()], ["#hex", 4]);

  page.back();
  assert.deepEqual([page.address(), page.selected("left")], ["", "README.md"]);
  page.back();
  assert.deepEqual([page.address(), page.selected("left")], ["#editing", "Guide.md"]);
  page.forward();
  page.forward();
  assert.deepEqual([page.address(), page.entries()], ["#hex", 4]);
  assert.ok(page.names("left").includes("Tape 0224 1130.wav"));
});

test("the README's links go to addresses that Back returns from", async () => {
  const page = await mountConcept();
  const link = page.$$("#right-body a[data-disk-path]").find(each => each.textContent === "Read the app’s entitlements");
  assert.equal(link.href, "#under-the-hood/twinpanes-entitlements");
  assert.equal(page.click(link, { metaKey: true }).defaultPrevented, false, "a new tab is the browser's");
  assert.ok(page.click(link).defaultPrevented);
  assert.equal(page.selected("left"), "TwinPanes.entitlements");
  assert.equal(page.address(), "#under-the-hood");
  page.back();
  assert.equal(page.selected("left"), "README.md");
});

test("the links of the editor's preview keep their addresses as it is typed in", async () => {
  const page = await mountConcept();
  page.key("F4");
  page.fire(page.$("#edit-textarea"), "input");
  const link = page.$$("#edit-live-md a[data-disk-path]").find(each => each.textContent === "Read the app’s entitlements");
  assert.equal(link.href, "#under-the-hood/twinpanes-entitlements");
});

test("Back and Forward tell apart the folders a visitor made, whatever their addresses", async () => {
  for (const [name, address] of [["Фото", ""], ["Editing!", "#editing"]]) {
    const page = await mountConcept();
    page.key("F7");
    page.$("#prompt-input").value = name;
    page.fire(page.$("#prompt-form"), "submit");
    page.click(page.row("left", name));
    page.key("Enter");
    assert.deepEqual([page.address(), page.entries()], [address, 2], name);
    page.back();
    assert.ok(page.names("left").includes("README.md"), name);
    page.forward();
    assert.ok(page.$("#left-breadcrumbs").textContent.endsWith(name), name);
  }
});

test("an address that names nothing shows the README and is taken away", async () => {
  const page = await mountConcept({ hash: "#gone" });
  assert.deepEqual([page.selected("left"), page.address()], ["README.md", ""]);
  page.go("#hex");
  page.go("#nowhere");
  assert.deepEqual([page.selected("left"), page.address()], ["README.md", ""]);
});

test("Back closes a dialog and stops an operation that was waiting on a question", async () => {
  const page = await mountConcept();
  page.go("#file-work");
  page.click("#btn-open-download");
  page.back();
  assert.equal(page.$("#install-modal").classList.contains("open"), false);
  page.forward();
  page.click(page.row("left", "Shelf List.txt"));
  page.click("#fk-f5");
  await settled();
  page.click("#fk-f5");
  await settled();
  assert.ok(page.$("#conflict-modal").classList.contains("open"));
  page.back();
  await settled();
  assert.equal(page.$("#conflict-modal").classList.contains("open"), false);
  assert.equal(page.selected("left"), "README.md");
});

test("on a phone, a link to a folder shows its guide", async () => {
  const page = await mountConcept({ width: 375, hash: "#quick-view" });
  assert.equal(page.$("body").classList.contains("mob-show-right"), true);
  assert.match(page.$("#right-header").textContent, /Guide\.md/);
});
