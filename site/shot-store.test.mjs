// The website's screenshots live in R2: how they are published and served.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { namesModule, planShots } from "../scripts/publish-site-screenshots.mjs";
import worker from "./worker.js";

const HASH = "0123456789abcdef";
const PATH = `/shots/hex-indigo-dark.${HASH}.webp`;

/** A stand-in for the bucket, holding one capture. */
const bucket = () => {
  const object = { body: "webp", httpEtag: '"tag"', size: 4 };
  const find = async key => (key === PATH.slice(1) ? object : null);
  return { get: find, head: find };
};
const request = (path, method = "GET") =>
  worker.fetch(new Request("https://twin-panes.edudar.dev" + path, { method }), { SHOTS: bucket() });

test("a screenshot is served from the bucket, to be kept for good", async () => {
  const response = await request(PATH);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "image/webp");
  assert.equal(response.headers.get("cache-control"), "public, max-age=31536000, immutable");
  assert.equal(response.headers.get("etag"), '"tag"');
  assert.equal(await response.text(), "webp");
  const head = await request(PATH, "HEAD");
  assert.equal(head.status, 200);
  assert.equal(await head.text(), "");
});

test("only a screenshot's own name reaches the bucket", async () => {
  for (const path of ["/shots/hex-indigo-light." + HASH + ".webp", "/shots/hex-indigo-dark.webp", "/shots/other"]) {
    assert.equal((await request(path)).status, 404, path);
  }
  assert.equal((await request(PATH, "POST")).status, 405);
});

/** The start of a plain lossy WebP of the given size. */
function webp(width, height, fill = 0) {
  const bytes = Buffer.alloc(32, fill);
  bytes.write("RIFF", 0);
  bytes.write("WEBPVP8 ", 8);
  bytes.writeUInt16LE(width, 26);
  bytes.writeUInt16LE(height, 28);
  return bytes;
}
const captures = (themes, size = [1280, 765]) => new Map(["panels", "quick", "hex"].flatMap(view =>
  themes.flatMap(theme => ["light", "dark"].map(mode => [`${view}-${theme}-${mode}.webp`, webp(...size)]))));

test("a capture is stored under its content's hash", () => {
  const files = captures(["indigo"]);
  files.set("hex-indigo-dark.webp", webp(1280, 765, 1));
  const shots = planShots(files, ["indigo"]);
  assert.equal(shots.length, 6);
  for (const { name, hash, key } of shots) {
    assert.match(hash, /^[0-9a-f]{16}$/);
    assert.equal(key, `shots/${name}.${hash}.webp`);
  }
  assert.equal(new Set(shots.map(shot => shot.hash)).size, 2);
});

test("an incomplete set, a stray file or another size is not published", () => {
  const missing = captures(["indigo"]);
  missing.delete("hex-indigo-dark.webp");
  assert.throws(() => planShots(missing, ["indigo"]), /hex-indigo-dark\.webp is missing/);
  assert.throws(() => planShots(captures(["indigo", "old"]), ["indigo"]), /panels-old-light\.webp is not/);
  assert.throws(() => planShots(captures(["indigo"], [640, 480]), ["indigo"]), /640x480/);
});

test("a hidden file, as Finder leaves behind, is not taken for a capture", () => {
  const files = captures(["indigo"]);
  files.set(".DS_Store", Buffer.alloc(8));
  assert.equal(planShots(files, ["indigo"]).length, 6);
});

test("the names module says each capture's hash, in order", async () => {
  const source = namesModule([{ name: "b", hash: "2" }, { name: "a", hash: "1" }]);
  const { SHOT_HASHES } = await import("data:text/javascript," + encodeURIComponent(source));
  assert.deepEqual(Object.entries(SHOT_HASHES), [["a", "1"], ["b", "2"]]);
});
