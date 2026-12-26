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
const SETTLE_MS = 150;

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

test("a picture that changes while its bytes are read isn't drawn from them", async () => {
  const { page } = await opened({ loaded: true });
  let answer;
  globalThis.fetch = () => new Promise(resolve => { answer = resolve; });
  // A theme's capture that no other test has read.
  const image = Object.assign(page.$(".banner-frame img"), { currentSrc: "/other.webp" });
  page.click("#xray-toggle");
  await settled();
  Object.assign(image, { currentSrc: "/another.webp", complete: false });
  answer({ ok: true, arrayBuffer: async () => new ArrayBuffer(16) });
  await settled();
  assert.equal(page.$(".byte-picture"), null);
});

/** A screenshot on the page, a canvas that draws nothing, and `load` to give it a capture. */
async function screenshot(t) {
  const { page } = await opened({ loaded: false }), create = document.createElement;
  // Steps past the wait for a picture's size to settle. Mounting sets timers of its own, so after it.
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const ink = new Proxy({ getImageData: (x, y, width, height) => ({ data: new Uint8ClampedArray(width * height * 4) }) },
    { get: (target, name) => target[name] ?? (() => {}) });
  let draws = 0;
  const toDataURL = () => `data:,${++draws}`;
  document.createElement = tag => (tag === "canvas" ? { getContext: () => ink, toDataURL } : create(tag));
  globalThis.devicePixelRatio = 2;
  const picture = page.$("#preview-scroll picture[data-shot]"), image = picture.querySelector("img");
  // Small, so there are few pixels to go through.
  let width = 80;
  image.getBoundingClientRect = () => ({ left: 0, top: 0, width, height: 64 });
  /** Has X-ray look at the page again. */
  const look = async () => {
    page.click("#xray-toggle");
    page.click("#xray-toggle");
    await settled();
  };
  return {
    page,
    /** How many drawings have been made so far. */
    draws: () => draws,
    /** Gives the screenshot another width, and `wait` milliseconds. */
    async resize(to, wait) {
      width = to;
      await look();
      t.mock.timers.tick(wait);
      await settled();
    },
    drawing: () => picture.parentElement.querySelector(".byte-picture"),
    facts: () => picture.parentElement.querySelector(".xray-facts"),
    /** Gives the screenshot another capture and lets X-ray see it. */
    async load(address) {
      Object.assign(image, { currentSrc: address, complete: true, naturalWidth: 1600, naturalHeight: 1000 });
      page.click("#xray-toggle");
      page.click("#xray-toggle");
      t.mock.timers.tick(SETTLE_MS);
      await settled();
    }
  };
}
const found = () => ({ ok: true, arrayBuffer: async () => new ArrayBuffer(16) });

test("another capture whose bytes can't be read is left in sight", async t => {
  t.mock.method(console, "warn", () => {});
  const shot = await screenshot(t);
  globalThis.fetch = async () => found();
  shot.page.click("#xray-toggle");
  await shot.load("/indigo.webp");
  assert.ok(shot.drawing());
  globalThis.fetch = async () => { throw new Error("offline"); };
  await shot.load("/kiln.webp");
  assert.equal(shot.drawing(), null);
  assert.equal(shot.facts(), null);
  // The first theme again, which was drawn once already.
  await shot.load("/indigo.webp");
  assert.ok(shot.drawing());
});

test("an earlier capture's failure leaves the newer one to be drawn", async t => {
  t.mock.method(console, "warn", () => {});
  const shot = await screenshot(t), requests = {};
  globalThis.fetch = address => new Promise((resolve, reject) => { requests[address] = { resolve, reject }; });
  shot.page.click("#xray-toggle");
  await shot.load("/first.webp");
  await shot.load("/second.webp");
  requests["/first.webp"].reject(new Error("offline"));
  await settled();
  requests["/second.webp"].resolve(found());
  await settled();
  await settled();
  assert.ok(shot.drawing());
});

test("another capture keeps the marks of the app's parts, without another set", async t => {
  const shot = await screenshot(t);
  globalThis.fetch = async () => found();
  shot.page.click("#xray-toggle");
  await shot.load("/indigo.webp");
  const marks = shot.page.$$(".shot-part").length;
  assert.ok(marks > 0);
  await shot.load("/kiln.webp");
  assert.equal(shot.page.$$(".shot-part").length, marks);
});

test("a picture given a new size is drawn again only once the size has settled", async t => {
  const shot = await screenshot(t);
  globalThis.fetch = async () => found();
  shot.page.click("#xray-toggle");
  await shot.load("/settling.webp");
  assert.equal(shot.draws(), 1);
  await shot.resize(90, SETTLE_MS - 1);
  await shot.resize(100, SETTLE_MS - 1);
  assert.equal(shot.draws(), 1);
  await shot.resize(100, SETTLE_MS);
  assert.equal(shot.draws(), 2);
});

test("a capture that comes back at the same size isn't drawn again", async t => {
  const shot = await screenshot(t);
  globalThis.fetch = async () => found();
  shot.page.click("#xray-toggle");
  await shot.load("/light.webp");
  await shot.load("/dark.webp");
  const source = shot.drawing().src;
  await shot.load("/light.webp");
  assert.equal(shot.draws(), 2);
  assert.notEqual(shot.drawing().src, source);
});
