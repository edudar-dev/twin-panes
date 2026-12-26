// Run with: node --test site/worker.test.mjs
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { SHOT_PATH } from "./shot-store.js";
import worker from "./worker.js";

const ORIGIN = "https://twin-panes.edudar.dev";
const INDEX = ["try", "formats", "markdown", "hex", "themes", "keyboard", "install", "next"];

const request = (path, method = "GET") => worker.fetch(new Request(ORIGIN + path, { method }));
const page = async () => (await request("/")).text();
const asset = name => new URL("./public/" + name, import.meta.url);
/** Every address the browser would load, as opposed to one a visitor may follow. */
const loaded = html => [...html.matchAll(/<(?:script|img)\b[^>]*?\ssrc="([^"]*)"|<link\b[^>]*?\shref="([^"]*)"/g)]
  .map(match => match[1] ?? match[2]);

/** A module and everything it imports, as paths on the site. */
const scriptModules = (path, seen = new Set()) => {
  if (seen.has(path)) return [...seen];
  seen.add(path);
  for (const [, target] of readFileSync(asset(path.slice(1)), "utf8").matchAll(/^import [^;]*?from ['"]([^'"]+)['"];/gms)) {
    scriptModules(new URL(target, ORIGIN + path).pathname, seen);
  }
  return [...seen];
};

test("the page is served at / and /index.html, cached for five minutes", async () => {
  for (const path of ["/", "/index.html"]) {
    const response = await request(path);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("content-type"), "text/html; charset=utf-8");
    assert.equal(response.headers.get("cache-control"), "public, max-age=300");
  }
});

test("HEAD has no body, other methods are refused and other paths are not found", async () => {
  const head = await request("/", "HEAD");
  assert.equal(head.status, 200);
  assert.equal(await head.text(), "");
  assert.equal((await request("/", "POST")).status, 405);
  assert.equal((await request("/install.sh")).status, 404);
});

test("the eight index entries each lead to a section", async () => {
  const html = await page();
  assert.match(html, /Eight paws\.<br><em>Built for the keyboard\.<\/em>/);
  assert.deepEqual([...html.matchAll(/<a href="#([\w-]+)"><b>\d\d<\/b>/g)].map(m => m[1]), INDEX);
  for (const id of INDEX) assert.ok(html.includes(`<section id="${id}">`), id);
});

test("the page loads only its own files, and each one exists", async () => {
  const sources = loaded(await page()).filter(source => !source.startsWith("data:"));
  assert.ok(sources.includes("/mock.js"));
  for (const source of sources) {
    // A screenshot comes from R2; shots.test.mjs holds which there are.
    if (SHOT_PATH.test(source)) continue;
    assert.match(source, /^\/[\w-]+\.\w+$/);
    assert.ok(existsSync(asset(source.slice(1))), source);
  }
  for (const name of ["mock.js", "samples.js", "shots.js", "gutters.js", "pull-back.js", "pull-back-view.js", "formats.js", "sample-files.js", "themes.css", "mock.css", "page.css"]) {
    assert.doesNotMatch(readFileSync(asset(name), "utf8"), /url\(["']?https?:|\bfetch\(|from "https?:/, name);
  }
});

test("downloads are marked coming soon and offer nothing that would fail", async () => {
  const html = await page();
  assert.match(html, /Download<span class="soon">coming soon<\/span>/);
  assert.match(html, /Homebrew<span class="soon">coming soon<\/span>/);
  assert.doesNotMatch(html, /brew install|\.dmg"|releases\/download/);
  assert.match(html, /macOS 15 Sequoia or later/);
});

test("nothing from the mockup's review bar is left", async () => {
  const scripts = loaded(await page()).filter(source => source.endsWith(".js"))
    .map(source => readFileSync(asset(source.slice(1)), "utf8"));
  for (const text of [await page(), ...scripts]) assert.doesNotMatch(text, /postMessage|addEventListener\("message"/);
});

// :focus-visible does not match focus gained by a click until a key is pressed.
test("the mock app's focus border does not depend on how focus arrived", () => {
  const css = readFileSync(asset("mock.css"), "utf8");
  assert.match(css, /^#app:focus-within \{ box-shadow: 0 0 0 3px var\(--warm\)/m);
});

test("the concept page is linked, says what it is, links back and loads only its own files", async () => {
  assert.match(await page(), /<a class="way" href="\/concept\/"/);
  const html = readFileSync(asset("concept/index.html"), "utf8");
  assert.match(html, /<title>Twin Panes: the website in the app’s own window<\/title>/);
  assert.match(html, /<a class="brand-domain" href="\/"/);
  const sources = loaded(html).filter(source => !source.startsWith("data:"));
  assert.deepEqual(sources, ["/concept/theme.js", "/themes.css", "/concept/concept.css", "/gutters.js", "/concept/concept.js"]);
  const modules = scriptModules("/concept/concept.js");
  assert.ok(modules.includes("/formats.js"), "the concept uses the current site's formatters");
  const code = source => readFileSync(asset(source.slice(1)), "utf8");
  for (const source of [...sources, ...modules]) assert.doesNotMatch(code(source), /url\(["']?https?:|from "https?:|from 'https?:/, source);
  // X-ray reads the bytes of the pictures on the page, at the addresses they are shown from.
  assert.deepEqual([...sources, ...modules].filter(source => /\bfetch\(/.test(code(source))), ["/concept/picture-layer.js"]);
});

test("the concept page shows the same banner as the current website", async () => {
  assert.match(await page(), /<img src="\/hero\.webp"/);
  assert.match(readFileSync(asset("concept/facts.js"), "utf8"), /const BANNER_URL = '\/hero\.webp';/);
});

test("the concept page offers no download that would fail", () => {
  for (const path of ["/concept/index.html", ...scriptModules("/concept/concept.js")]) {
    assert.doesNotMatch(readFileSync(asset(path.slice(1)), "utf8"), /brew install|\.dmg|releases\/download|SHA-256/, path);
  }
  assert.match(readFileSync(asset("concept/index.html"), "utf8"), /There’s no download yet/);
});
