// The way from the landing page's banner into the new site and back, on the page as served.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { Element, Target, dispatch, parse } from "./concept-stub.mjs";
import { landingPage } from "./page.js";

const SITE = "/concept/", FRAME_MS = 16, LONG_ENOUGH_MS = 1500;
const BANNER = { left: 0, top: 80, width: 1280, height: 480, right: 1280, bottom: 560 };
const ARTWORK = { left: -200, top: 20, width: 1920, height: 540, right: 1720, bottom: 560 };
const PICTURE = { left: 670, top: 100, width: 640, height: 180, right: 1310, bottom: 280 };
const DIVIDER = { left: 638, width: 4 };
let mounts = 0;

/** Opens the landing page and, unless `loads` is false, lets the new site load behind it. */
async function mount({ still = false, loads = true } = {}) {
  const html = parse(landingPage()).find(node => node.tagName === "HTML");
  const window = new Target(), idle = [], frames = [], went = [];
  const document = Object.assign(new Target(), {
    title: "Landing", documentElement: html, body: html.querySelector("body"),
    createElement: tag => new Element(tag), querySelector: selector => html.querySelector(selector)
  });
  document.activeElement = document.body;
  const entries = [{ pathname: "/", search: "", hash: "" }];
  let at = 0, clock = 0;
  const location = { assign: url => went.push(url) };
  const arrive = () => Object.assign(location, entries[at]);
  const entry = url => { const { pathname, search, hash } = new URL(url, "https://site.test"); return { pathname, search, hash }; };
  const travel = step => { at += step; arrive(); dispatch(window, "popstate"); };
  const history = {
    pushState(_, __, url) { entries.splice(++at, entries.length, entry(url)); arrive(); },
    replaceState(_, __, url) { entries[at] = entry(url); arrive(); }
  };
  arrive();
  Object.assign(globalThis, {
    window, document, location, history, innerWidth: BANNER.width, innerHeight: 800,
    addEventListener: window.addEventListener.bind(window),
    matchMedia: () => ({ matches: still }),
    getComputedStyle: () => ({ objectFit: "fill", objectPosition: "50% 50%", backgroundColor: "rgb(30, 35, 56)" }),
    requestIdleCallback: run => idle.push(run),
    requestAnimationFrame: run => frames.push(run),
    setTimeout: run => frames.push(run), clearTimeout: id => { frames[id - 1] = () => {}; }
  });
  const spread = html.querySelector(".spread"), way = spread.querySelector(".way");
  const box = (element, rect) => Object.assign(element, { getBoundingClientRect: () => rect });
  box(spread, BANNER);
  box(spread.querySelector(".plate img"), ARTWORK);
  spread.querySelector(".plate").clientTop = 1;
  await import(`./public/pull-back.js?mount=${++mounts}`);

  const settle = async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); };
  const frame = spread.querySelector("iframe"), inner = new Target(), replaced = [];
  const site = new Target();
  const root = parse("<main id=\"workspace\"><div id=\"divider\"></div><img class=\"banner-img\"><a id=\"home\" href=\"/\">Current site</a><a id=\"code\" href=\"https://github.com/\">Code</a></main>")[0];
  box(root.querySelector("#divider"), DIVIDER);
  const picture = Object.assign(box(root.querySelector("img"), PICTURE), { decode: async () => {} });
  Object.assign(site, { title: "New site", body: root, querySelector: selector => selector === "#workspace" ? root : root.querySelector(selector) });
  const arrived = async () => {
    Object.assign(frame, {
      contentDocument: site,
      contentWindow: Object.assign(inner, { location: { hash: "", replace: url => replaced.push(url) }, focus() { inner.focused = true; } })
    });
    dispatch(frame, "load", {}, false);
    await settle();
  };
  const page = {
    spread, way, frame, picture, site, inner, root, went, replaced, document,
    portal: spread.querySelector(".portal"), glass: spread.querySelector(".glass"), idle, arrived,
    address: () => location.pathname + location.search + location.hash,
    back: () => travel(-1), forward: () => travel(1),
    /** Lets the page run for a while, frame by frame. */
    async run(ms = LONG_ENOUGH_MS) {
      for (const end = clock + ms; clock < end; clock += FRAME_MS) {
        for (const each of frames.splice(0)) each(clock);
        await settle();
      }
    },
    point(on) {
      way.matches = selector => on && selector.includes(":hover");
      dispatch(way, on ? "pointerenter" : "pointerleave", { pointerType: "mouse" }, false);
    },
    follow: init => dispatch(way, "click", { button: 0, ...init })
  };
  for (const run of idle) run();
  if (loads && idle.length) await arrived();
  return page;
}
const seen = page => page.portal.classList.contains("seen");
const inside = page => page.portal.classList.contains("inside");
const camera = page => page.frame.style.transform;

test("the banner's way in is a link that works by itself", async () => {
  const html = landingPage();
  assert.match(html, /<a class="way" href="\/concept\/" aria-label="README\.md[^"]*"/);
  assert.equal(html.match(/href="\/concept\/"/g).length, 1);
  assert.match(html, /src="\/pull-back\.js"/);
});

test("pointing at it shows the window inside the banner, and leaving puts the banner back", async () => {
  const page = await mount();
  assert.ok(!seen(page));
  page.point(true);
  await page.run();
  assert.ok(seen(page));
  assert.match(camera(page), /^translate\(0px, 0px\) scale\(1\)$/);
  assert.equal(page.address(), "/");
  page.point(false);
  await page.run();
  assert.ok(!seen(page));
  assert.match(camera(page), /scale\(3\)/, "it left from the banner's own picture");
});

test("the shade behind the headline ends at the window's divider all through the move", async () => {
  const page = await mount(), middle = DIVIDER.left + DIVIDER.width / 2;
  page.point(true);
  for (let frame = 0; frame < 20; frame++) {
    await page.run(FRAME_MS);
    if (!seen(page)) continue;
    const [x, , zoom] = camera(page).match(/-?[\d.]+/g).map(Number);
    const edge = parseFloat(page.glass.style["--middle"]);
    assert.ok(Math.abs(edge - Math.max(0, x + middle * zoom)) < 1e-6, `frame ${frame}: ${edge}`);
  }
  assert.ok(seen(page));
});

test("opening it changes the address and loads no page", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  assert.ok(inside(page));
  assert.deepEqual(page.went, []);
  assert.equal(page.address(), SITE);
  assert.equal(page.document.title, "New site");
  assert.ok(!page.frame.inert && !page.frame.hasAttribute("aria-hidden") && page.inner.focused);
});

test("once open, the hidden label can't bring the banner back", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  page.point(true);
  await page.run();
  page.point(false);
  await page.run();
  assert.ok(inside(page));
  assert.equal(page.glass.style.clipPath, "none", "all of the window still shows");
});

test("Back returns to the landing page as it was, and Forward to the window", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  page.back();
  await page.run();
  assert.ok(!seen(page) && !inside(page) && page.frame.inert);
  assert.equal(page.document.title, "Landing");
  assert.equal(page.document.documentElement.style.overflow, "");
  assert.equal(page.document.activeElement, page.way);
  page.forward();
  await page.run();
  assert.ok(inside(page));
});

test("Forward in the middle of the way back isn't lost", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  page.back();
  await page.run(100);
  page.forward();
  await page.run();
  assert.ok(inside(page));
  assert.equal(page.address(), SITE);
});

test("the window's link to the current site is the way back, and other links leave the page", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  dispatch(page.site, "click", { target: page.root.querySelector("#code") });
  assert.equal(page.root.querySelector("#code").target, "_top");
  const event = dispatch(page.site, "click", { target: page.root.querySelector("#home") });
  assert.ok(event.defaultPrevented);
  await page.run();
  assert.ok(!inside(page));
  assert.equal(page.address(), "/");
});

test("the address follows the folder open in the window, and the next look starts afresh", async () => {
  const page = await mount();
  page.follow();
  await page.run();
  page.inner.location.hash = "#hex";
  dispatch(page.inner, "placechange");
  assert.equal(page.address(), "/concept/#hex");
  page.back();
  await page.run();
  assert.deepEqual(page.replaced, [SITE]);
});

test("Forward to a folder shows it in a window that was loaded afresh", async () => {
  const page = await mount();
  history.pushState(null, "", "/concept/#hex");
  page.back();
  page.forward();
  await page.run();
  assert.ok(inside(page));
  assert.deepEqual(page.replaced, ["/concept/#hex"]);
});

test("all of the open window takes the pointer, and nothing over it does", () => {
  const css = readFileSync(new URL("./public/page.css", import.meta.url), "utf8");
  const taking = [...css.matchAll(/([^{}]+)\{[^{}]*pointer-events: auto[^{}]*\}/g)].map(match => match[1].trim());
  assert.deepEqual(taking.filter(selector => /glass|portal|inside/.test(selector)), [".inside .glass iframe"]);
});

test("the landing page behind the open window is out of the keyboard's reach until Back", async () => {
  const page = await mount(), { body } = page.document;
  const reachable = () => body.querySelectorAll("a, button, input, summary").filter(each => each.focusable);
  const before = reachable().length;
  assert.ok(before > 0);
  page.follow();
  await page.run();
  assert.deepEqual(reachable().map(each => each.textContent), []);
  assert.ok(!page.frame.closest("[inert]"));
  assert.ok(!page.frame.hasAttribute("tabindex"), "Tab comes back round into the window");
  page.back();
  await page.run();
  assert.equal(reachable().length, before);
  assert.equal(page.frame.tabIndex, -1);
});

test("a click for a new tab is the browser's", async () => {
  const page = await mount();
  for (const key of ["metaKey", "ctrlKey", "shiftKey"]) assert.ok(!page.follow({ [key]: true }).defaultPrevented, key);
  assert.ok(!seen(page));
});

test("before the site has loaded, and with reduced motion, it is a plain link", async () => {
  const early = await mount({ loads: false });
  assert.ok(!early.follow().defaultPrevented);
  const still = await mount({ still: true });
  assert.equal(still.idle.length, 0, "nothing is loaded for a preview that won't show");
  still.point(true);
  await still.run();
  assert.ok(!seen(still));
  assert.ok(!still.follow().defaultPrevented);
});
