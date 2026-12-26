// When X-ray draws the page's pictures from their bytes, and when it leaves them alone.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { mountConcept } from "./concept-stub.mjs";

/** The README with its banner loaded, or not, and the addresses that X-ray asks for its bytes. */
async function opened({ loaded }) {
  const page = await mountConcept(), asked = [];
  Object.assign(globalThis, {
    requestAnimationFrame: run => run(),
    getComputedStyle: () => ({}),
    // Drawing again once a size has settled is left out: nothing here changes size.
    setTimeout: () => 0,
    fetch: async address => {
      asked.push(address);
      throw new Error("offline");
    }
  });
  Object.assign(page.$(".banner-frame img"), { complete: loaded, naturalWidth: loaded ? 3640 : 0, currentSrc: "/hero.webp" });
  return { page, asked };
}
const settled = () => new Promise(resolve => setImmediate(resolve));

test("a picture that hasn't loaded isn't asked for", async () => {
  const { page, asked } = await opened({ loaded: false });
  page.click("#xray-toggle");
  await settled();
  assert.deepEqual(asked, []);
});

test("a picture whose bytes can't be read stays as it is, and is tried again", async t => {
  t.mock.method(console, "warn", () => {});
  const { page, asked } = await opened({ loaded: true });
  assert.deepEqual(asked, [], "X-ray is off");
  page.click("#xray-toggle");
  await settled();
  assert.deepEqual(asked, ["/hero.webp"]);
  assert.equal(page.$(".byte-picture"), null);
  page.click("#xray-toggle");
  page.click("#xray-toggle");
  await settled();
  assert.equal(asked.length, 2);
  assert.equal(page.$(".byte-picture"), null);
});
