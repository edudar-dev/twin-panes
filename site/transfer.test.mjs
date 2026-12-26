// What the concept mock's F5 and F6 do with taken names, as the app does.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { conflictChoices, keepBothName, transfer } from "./public/immersive/transfer.js";

const file = (name, content = name) => ({ name, type: "file", content });
const folder = (name, ...children) => ({ name, type: "dir", children });
/** A list's files as "name=content" and its folders as their own lists. */
const tree = list => list.map(item => item.type === "dir" ? { [item.name]: tree(item.children) } : `${item.name}=${item.content}`);

/** Answers the questions in turn, noting what was asked; an unexpected question fails. */
function answers(...replies) {
  const asked = [];
  const ask = async ({ item, folder, choices }) => {
    asked.push([item.name, folder, choices.join(" ")]);
    const reply = replies.shift();
    assert.ok(reply, `unexpected question about ${item.name}`);
    const [choice, applyToAll = false] = [reply].flat();
    return { choice, applyToAll };
  };
  return { asked, ask };
}

/** Runs a transfer of the first item of `from`. */
const run = (from, into, move, ask) => transfer(from[0], { from, into, folder: "there", move, ask });

test("a free name is copied or moved without a question", async () => {
  for (const move of [false, true]) {
    const from = [file("a.txt")], into = [];
    const { ask } = answers();
    assert.deepEqual(await run(from, into, move, ask), { name: "a.txt", stopped: false });
    assert.deepEqual(tree(into), ["a.txt=a.txt"]);
    assert.equal(from.length, move ? 0 : 1);
  }
});

test("a copy is its own item", async () => {
  const from = [folder("f", file("a.txt"))], into = [];
  await run(from, into, false, answers().ask);
  into[0].children[0].content = "changed";
  assert.equal(from[0].children[0].content, "a.txt");
});

test("a taken name is asked about, and Skip and Stop leave both as they are", async () => {
  for (const move of [false, true]) {
    for (const choice of ["skip", "stop"]) {
      const from = [file("a.txt", "new")], into = [file("a.txt", "old")];
      const { asked, ask } = answers(choice);
      assert.deepEqual(await run(from, into, move, ask), { name: null, stopped: choice === "stop" });
      assert.deepEqual(asked, [["a.txt", "there", "replace skip keepBoth stop"]]);
      assert.deepEqual([tree(from), tree(into)], [["a.txt=new"], ["a.txt=old"]]);
    }
  }
});

test("Replace puts the new item where the old one was", async () => {
  for (const move of [false, true]) {
    const from = [file("b", "new")], into = [file("a"), file("b", "old"), file("c")];
    await run(from, into, move, answers("replace").ask);
    assert.deepEqual(tree(into), ["a=a", "b=new", "c=c"]);
    assert.equal(from.length, move ? 0 : 1);
  }
});

test("Keep Both takes the next free name", async () => {
  for (const move of [false, true]) {
    const from = [file("a.txt", "new")], into = [file("a.txt", "old"), file("a 2.txt", "other")];
    assert.deepEqual(await run(from, into, move, answers("keepBoth").ask), { name: "a 3.txt", stopped: false });
    assert.deepEqual(tree(into), ["a.txt=old", "a 2.txt=other", "a 3.txt=new"]);
    assert.deepEqual(tree(from), move ? [] : ["a.txt=new"]);
  }
});

test("Keep Both numbers names as the app does", () => {
  // The cases of TwinPanesCore's KeepBothName.
  for (const [name, taken, next] of [
    ["photo.jpg", [], "photo 2.jpg"],
    ["photo 2.jpg", [], "photo 3.jpg"],
    ["Tape 0224 1130.wav", [], "Tape 0224 1131.wav"],
    ["notes", ["notes 2"], "notes 3"],
    [".profile", [], ".profile 2"],
    ["Twin Panes.app", [], "Twin Panes 2.app"],
    // A time in milliseconds is past what a floating-point number counts.
    ["log 20260101120000123.txt", ["log 20260101120000124.txt"], "log 20260101120000125.txt"]
  ]) {
    let tries = 0;
    assert.equal(keepBothName(name, other => {
      assert.ok(++tries < 5, `${name}: no free name found`);
      return taken.includes(other);
    }), next, name);
  }
});

test("a name is taken whatever its case", async () => {
  const from = [file("A.TXT", "new")], into = [file("a.txt", "old")];
  assert.equal((await run(from, into, false, answers("keepBoth").ask)).name, "A 2.TXT");
});

test("only two folders can be merged", () => {
  const a = file("a"), d = folder("a");
  assert.deepEqual(conflictChoices(d, folder("a")), ["merge", "replace", "skip", "keepBoth", "stop"]);
  for (const [item, existing] of [[a, d], [d, a], [a, file("a")]]) {
    assert.deepEqual(conflictChoices(item, existing), ["replace", "skip", "keepBoth", "stop"]);
  }
});

test("an item that would land on itself can't replace or merge, as in the app", () => {
  for (const item of [file("a"), folder("d")]) assert.deepEqual(conflictChoices(item, item), ["keepBoth", "skip", "stop"]);
});

const merging = () => ({
  from: [folder("f", file("one", "new"), file("two", "new"), file("three", "new"), folder("sub", file("deep", "new")))],
  into: [folder("f", file("one", "old"), file("two", "old"), folder("sub", file("kept", "old")))]
});

test("Merge goes into the folder and asks about each taken name there", async () => {
  const { from, into } = merging();
  const { asked, ask } = answers("merge", "replace", "skip", "merge");
  assert.deepEqual(await run(from, into, false, ask), { name: "f", stopped: false });
  assert.deepEqual(asked.map(([name, where]) => `${name} in ${where}`), ["f in there", "one in f", "two in f", "sub in f"]);
  assert.deepEqual(tree(into), [{ f: ["one=new", "two=old", { sub: ["kept=old", "deep=new"] }, "three=new"] }]);
  assert.deepEqual(tree(from), tree(merging().from), "a copy leaves its source");
});

test("a merged move takes what arrived and leaves what was skipped", async () => {
  const { from, into } = merging();
  await run(from, into, true, answers("merge", "replace", "skip", "merge").ask);
  assert.deepEqual(tree(from), [{ f: ["two=new"] }]);
  const all = merging();
  await run(all.from, all.into, true, answers("merge", "replace", "replace", "merge").ask);
  assert.deepEqual(all.from, []);
});

test("Stop ends a merge, keeping what's done", async () => {
  const { from, into } = merging();
  assert.deepEqual(await run(from, into, true, answers("merge", "replace", "stop").ask), { name: "f", stopped: true });
  assert.deepEqual(tree(into), [{ f: ["one=new", "two=old", { sub: ["kept=old"] }] }]);
  assert.deepEqual(tree(from), [{ f: ["two=new", "three=new", { sub: ["deep=new"] }] }]);
});

test("Apply to All answers the rest of its kind, files or folders", async () => {
  const { from, into } = merging();
  const { asked, ask } = answers("merge", ["skip", true], "merge");
  await run(from, into, false, ask);
  assert.deepEqual(asked.map(([name]) => name), ["f", "one", "sub"], "the folder inside is still asked about");
  assert.deepEqual(tree(into), [{ f: ["one=old", "two=old", { sub: ["kept=old", "deep=new"] }, "three=new"] }]);
});

test("a remembered Merge is asked again where there's no folder to merge into", async () => {
  const from = [folder("f", folder("a"), folder("b"))], into = [folder("f", folder("a"), file("b"))];
  const { asked, ask } = answers(["merge", true], "skip");
  await run(from, into, false, ask);
  assert.deepEqual(asked.map(([name]) => name), ["f", "b"]);
});
