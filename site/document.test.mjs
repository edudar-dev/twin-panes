// The concept's page as it is served: its text without scripts, and what a shared link shows.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { HOME, makeDisk } from "./public/concept/disk.js";
import { BANNER_FACTS, BANNER_URL } from "./public/concept/facts.js";
import { BUILD_COMMANDS } from "./public/concept/guides.js";
import worker from "./worker.js";
import { SHOT_PATH } from "./shot-store.js";

const ORIGIN = "https://twin-panes.edudar.dev";
const file = path => new URL(`./public${path}`, import.meta.url);
const read = path => readFileSync(file(path), "utf8");

/** The files beside the Worker, as Cloudflare hands them to it. */
const ASSETS = { fetch: async request => new Response(read(new URL(request.url).pathname + "index.html")) };
const served = (path = "/concept/", method = "GET") => worker.fetch(new Request(ORIGIN + path, { method }), { ASSETS });
const page = async () => (await served()).text();
/** The part of the page that is read without scripts. */
const documentOf = html => html.split('<div class="documents md-view" role="main">')[1].split('<div class="desk frame"')[0];
const text = html => html.replace(/<[^>]+>/g, "").replace(/&#(\d+);/g, (_, code) => String.fromCharCode(code));

test("the served page holds the README, every folder's guide and the build steps", async () => {
  const shown = text(documentOf(await page()));
  const disk = makeDisk();
  const texts = [disk[HOME][0], ...disk[HOME].slice(1).map(folder => folder.children[0])];
  assert.equal(texts.length, 9);
  for (const { content } of texts) {
    // Every paragraph's plain words, as the reader gets them.
    for (const line of content.split("\n").filter(line => /^[A-Z][^`*[\]|]+$/.test(line))) assert.ok(shown.includes(line), line);
    assert.ok(shown.includes(content.match(/^# (.+)$/m)[1]));
  }
  for (const command of BUILD_COMMANDS.split("\n").filter(line => !line.startsWith("`"))) assert.ok(shown.includes(command), command);
});

test("every link and picture in the document leads somewhere", async () => {
  const html = documentOf(await page());
  const ids = [...html.matchAll(/ id="([^"]+)"/g)].map(match => match[1]);
  assert.equal(new Set(ids).size, ids.length, "each address is used once");
  const links = [...html.matchAll(/<a href="([^"]*)"/g)].map(match => match[1]);
  for (const link of links.filter(link => link.startsWith("#"))) assert.ok(ids.includes(link.slice(1)), link);
  for (const link of links.filter(link => !link.startsWith("#"))) assert.match(link, /^(\/$|https:\/\/)/, link);
  // The folders, and the files the README links to.
  for (const address of ["file-work", "quick-view", "whats-next", "editing/trail-notes-md", "under-the-hood/twinpanes-entitlements"]) {
    assert.ok(links.includes(`#${address}`), address);
  }
  assert.doesNotMatch(html, /data-disk-path|href="#"/);
  const images = [...html.matchAll(/<img [^>]*?src="([^"]*)"/g)].map(match => match[1]);
  assert.ok(images.includes(BANNER_URL));
  // A screenshot comes from R2; shots.test.mjs holds which there are.
  for (const image of images) assert.ok(SHOT_PATH.test(image) || existsSync(file(image)), image);
});

test("the document has one title, with the folders' headings below it", async () => {
  const html = documentOf(await page());
  assert.equal([...html.matchAll(/<h1>/g)].length, 1);
  assert.match(html, /<h2>File work<\/h2>/);
  assert.match(html, /<h3>Try it<\/h3>/);
});

test("without scripts, nothing says there is a window here", async () => {
  assert.doesNotMatch(text(documentOf(await page())), /window you’re in/);
  assert.match(makeDisk()[HOME][0].content, /window you’re in/);
});

test("scripts turn the document into the mock before the first paint", async () => {
  assert.match(read("/concept/theme.js"), /root\.dataset\.js = '';/);
  const css = read("/concept/concept.css");
  assert.match(css, /^:root\[data-js\] \.documents \{ display: none; \}$/m);
  assert.match(css, /^:root:not\(\[data-js\]\) body > :not\(\.documents\) \{ display: none; \}$/m);
  assert.doesNotMatch(await page(), /<noscript>|<!-- documents -->/);
});

test("a shared link shows the title, the description and the banner", async () => {
  const html = await page();
  const meta = name => html.match(new RegExp(`<meta (?:name|property)="${name}" content="([^"]*)"`))?.[1];
  assert.equal(meta("og:title"), html.match(/<title>(.*)<\/title>/)[1]);
  assert.equal(meta("og:description"), meta("description"));
  assert.equal(meta("og:url"), `${ORIGIN}/concept/`);
  assert.equal(meta("og:image"), ORIGIN + BANNER_URL);
  assert.equal(`${meta("og:image:width")} × ${meta("og:image:height")}`, BANNER_FACTS.split(" · ").at(-1));
  assert.ok(meta("og:image:alt"));
  assert.equal(meta("twitter:card"), "summary_large_image");
});

test("nothing a visitor reads calls the page a concept", async () => {
  const html = await page();
  const files = items => items.flatMap(item => item.children ? files(item.children) : [item.content ?? ""]);
  const attributes = [...html.matchAll(/ (?:content|title|alt|aria-label)="([^"]*)"/g)].map(match => match[1]);
  const shown = [text(html), ...attributes, ...Object.values(makeDisk()).flatMap(files)].join("\n");
  assert.doesNotMatch(shown.replaceAll(`${ORIGIN}/concept/`, ""), /concept/i);
});

test("while it is a concept, the page asks not to be indexed", async () => {
  assert.match(await page(), /<meta name="robots" content="noindex" \/>/);
});

test("the Worker is asked for the concept's page first, which is revalidated like its scripts", async () => {
  const config = JSON.parse(readFileSync(new URL("./wrangler.json", import.meta.url), "utf8"));
  assert.deepEqual(config.assets, { directory: "./public", binding: "ASSETS", run_worker_first: ["/concept/"] });
  const response = await served();
  assert.equal(response.headers.get("content-type"), "text/html; charset=utf-8");
  assert.equal(response.headers.get("cache-control"), "public, max-age=0, must-revalidate");
  assert.equal(await (await served("/concept/", "HEAD")).text(), "");
  assert.equal((await served("/concept/", "POST")).status, 405);
  const missing = { fetch: async () => new Response("gone", { status: 404 }) };
  assert.equal((await worker.fetch(new Request(`${ORIGIN}/concept/`), { ASSETS: missing })).status, 404);
});
