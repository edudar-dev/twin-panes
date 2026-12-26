// The colors of the screenshots that X-ray draws from their bytes.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { exposed, NIGHT } from "./public/concept/exposure.js";

/** A picture of nine parts `background` and one part `mark`, as a capture's window and its text are. */
const capture = (background, mark) => new Uint8ClampedArray([...Array(9).fill([...background, 255]), [...mark, 255]].flat());
const colorAt = (pixels, at) => [...pixels.slice(at * 4, at * 4 + 3)];
const light = color => color.reduce((sum, value) => sum + value);

test("a screenshot is a dark one in X-ray, light or dark as the app was", () => {
  for (const [background, mark] of [[[30, 32, 48], [220, 220, 230]], [[250, 250, 252], [40, 40, 50]]]) {
    const pixels = exposed(capture(background, mark));
    assert.deepEqual(colorAt(pixels, 0), NIGHT);
    assert.ok(light(colorAt(pixels, 9)) > light(NIGHT) * 4, "what stood out still does");
  }
});

test("a light screenshot's colors keep their hues", () => {
  const [red, green, blue] = colorAt(exposed(capture([255, 255, 255], [200, 60, 40])), 9);
  assert.ok(red > green && green > blue);
});

test("the capture itself is left as it was", () => {
  const pixels = capture([250, 250, 250], [0, 0, 0]);
  exposed(pixels);
  assert.deepEqual(colorAt(pixels, 0), [250, 250, 250]);
});
