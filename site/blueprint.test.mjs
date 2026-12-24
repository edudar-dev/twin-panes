// What the concept's X-ray says and where it says it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { BANNER_FACTS, windowFacts } from "./public/concept/facts.js";

test("the window's facts name its size, size class and pixel density", () => {
  assert.equal(windowFacts(390, 844, 3), "390 × 844 · phone · 3×");
  assert.equal(windowFacts(1440, 900, 2), "1440 × 900 · laptop · 2×");
  assert.equal(windowFacts(1234, 700, 1.3333333), "1234 × 700 · tablet · 1.33×");
});

test("the size classes change where the page's layout does", () => {
  const classOf = width => windowFacts(width, 800, 1).split(" · ")[1];
  const boundaries = { 779: "phone", 780: "tablet", 1279: "tablet", 1280: "laptop", 2079: "laptop", 2080: "ultra-wide" };
  for (const [width, name] of Object.entries(boundaries)) assert.equal(classOf(Number(width)), name, width);
});

/** A lossy WebP's pixel size: 14 bits each, after the VP8 chunk's frame tag and start code. */
function webpSize(bytes) {
  assert.equal(bytes.toString("ascii", 0, 4) + bytes.toString("ascii", 8, 16), "RIFFWEBPVP8 ");
  const [WIDTH_AT, HEIGHT_AT, SIZE_BITS] = [26, 28, 0x3fff];
  return [WIDTH_AT, HEIGHT_AT].map(at => bytes.readUInt16LE(at) & SIZE_BITS);
}

test("the banner's facts are its file's real format and size", () => {
  const [width, height] = webpSize(readFileSync(new URL("./public/hero.webp", import.meta.url)));
  assert.equal(BANNER_FACTS, `hero.webp · WebP · ${width} × ${height}`);
});
