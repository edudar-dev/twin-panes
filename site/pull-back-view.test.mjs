// The geometry of the move from the banner's picture to the window around it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { artworkOf, between, cameraOver, coverOpacity, isCovered } from "./public/pull-back-view.js";

const HERO = { width: 3640, height: 1024 };
const near = (actual, expected, about) => assert.ok(Math.abs(actual - expected) < 1e-6, `${about}: ${actual}, not ${expected}`);
const PICTURE = { s: 3, x: -2400, y: -360, top: 0, bottom: 480, shade: 0, cover: 1 };
const WINDOW = { s: 1, x: 0, y: 0, top: 0, bottom: 900, shade: 0, cover: 0 };

test("an image drawn whole is its box", () => {
  const box = { left: 10, top: 20, width: 728, height: 204.8 };
  assert.deepEqual(artworkOf({ box, natural: HERO, fit: "fill", position: "50% 50%" }), { left: 10, top: 20, width: 728 });
});

test("a cropped image's artwork runs past its box, by its focus point", () => {
  // Half as tall as the artwork, so drawn at half size: 1820 wide in a box of 820.
  const box = { left: 100, top: 50, width: 820, height: 512 };
  const artwork = artworkOf({ box, natural: HERO, fit: "cover", position: "72% 50%" });
  near(artwork.width, 1820, "width");
  near(artwork.left, 100 - 1000 * .72, "left");
  near(artwork.top, 50, "top");
});

test("the camera lays one artwork exactly over the other", () => {
  const banner = { left: -225, top: -57, width: 1890 }, picture = { left: 754, top: 105, width: 643 };
  const { s, x, y } = cameraOver(banner, picture);
  near(picture.left * s + x, banner.left, "left");
  near(picture.top * s + y, banner.top, "top");
  near(picture.width * s, banner.width, "width");
});

test("a move starts and ends exactly where it should", () => {
  assert.deepEqual(between(PICTURE, WINDOW, 0), PICTURE);
  assert.deepEqual(between(PICTURE, WINDOW, 1), WINDOW);
});

test("a zoom changes by an even factor and keeps one point still", () => {
  const steps = [.25, .5, .75].map(t => between(PICTURE, WINDOW, t));
  const still = { x: 2400 / (3 - 1), y: 360 / (3 - 1) };
  near(steps[0].s / steps[1].s, steps[1].s / steps[2].s, "factor");
  for (const { s, x, y } of steps) {
    near(still.x * s + x, still.x * 3 - 2400, "across");
    near(still.y * s + y, still.y * 3 - 360, "down");
  }
});

test("without a zoom the view slides evenly", () => {
  const inBanner = { ...WINDOW, y: 80, top: 80, bottom: 560, shade: 1 };
  const half = between(inBanner, WINDOW, .5);
  assert.deepEqual([half.s, half.y, half.top, half.bottom, half.shade], [1, 40, 40, 730, .5]);
});

test("the banner's artwork is whole at the picture and gone at the window", () => {
  assert.equal(coverOpacity(PICTURE), 1);
  assert.equal(coverOpacity(WINDOW), 0);
  assert.ok(isCovered(PICTURE));
  assert.ok(!isCovered(WINDOW));
  const halfway = coverOpacity(between(PICTURE, WINDOW, .5));
  assert.ok(halfway > 0 && halfway < 1);
});
