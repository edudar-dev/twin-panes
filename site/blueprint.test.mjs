// What the concept's X-ray says and where it says it.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { BANNER_FACTS, windowFacts } from "./public/immersive/facts.js";
import * as GUIDES from "./public/immersive/guides.js";
import { KEYS } from "./public/immersive/keys.js";
import { moduleMapHtml, MODULES } from "./public/immersive/modules.js";
import { PARTS, TAB_ORDER } from "./public/immersive/parts.js";
import { cardSpot, dotOn, placeTags } from "./public/immersive/placement.js";
import { readmeParts, VERSIONS } from "./public/immersive/technical.js";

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

const WINDOW = { x: 0, y: 0, width: 400, height: 300 };
const FULL = { width: 160, height: 30 };
const SHORT = { width: 70, height: 16 };
const part = (x, y, more) => ({ dot: { x, y }, sizes: [FULL, SHORT], ...more });

const overlaps = (a, b) => a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;
const holds = (box, { x, y }) => x >= box.x && x <= box.x + box.width && y >= box.y && y <= box.y + box.height;
/** Whether the line from `a` to `b` passes through `box`, walked in small steps. */
function crosses(a, b, box) {
  const STEPS = 200;
  return Array.from({ length: STEPS + 1 }, (_, i) => i / STEPS)
    .some(t => holds(box, { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }));
}

/** Fails if a tag leaves the window, covers another or a dot, or a leader runs through a tag. */
function assertClear(parts, spots, bounds, keep = []) {
  spots.forEach((spot, i) => {
    if (!spot) return;
    const { box, end } = spot;
    assert.ok(box.x >= bounds.x && box.x + box.width <= bounds.x + bounds.width, `${i} runs off sideways`);
    assert.ok(box.y >= bounds.y && box.y + box.height <= bounds.y + bounds.height, `${i} runs off the top or bottom`);
    assert.ok(holds(box, end), `${i}'s leader ends off its tag`);
    for (const kept of keep) assert.ok(!overlaps(box, kept), `${i} covers a kept control`);
    parts.forEach(({ dot }, j) => assert.ok(!holds(box, dot), `tag ${i} covers dot ${j}`));
    spots.forEach((other, j) => {
      if (j === i || !other) return;
      assert.ok(!overlaps(box, other.box), `tags ${i} and ${j} overlap`);
      assert.ok(!crosses(parts[j].dot, other.end, box), `${j}'s leader runs through tag ${i}`);
    });
  });
}

test("a lone tag takes its full size just off its dot, on the side it prefers", () => {
  const parts = [part(200, 150)];
  const [below] = placeTags(parts, WINDOW);
  assert.equal(below.size, 0);
  assert.ok(below.box.y > 150);
  assertClear(parts, [below], WINDOW);
  const [above] = placeTags([part(200, 150, { above: true })], WINDOW);
  assert.ok(above.box.y + above.box.height < 150);
});

test("tags of crowded dots keep clear of each other, and of the window's edges", () => {
  const corners = [part(4, 4), part(396, 4), part(4, 296), part(396, 296)];
  const cluster = [part(200, 150), part(215, 150), part(230, 150), part(200, 165), part(215, 165), part(230, 165)];
  const parts = [...corners, ...cluster];
  const spots = placeTags(parts, WINDOW);
  assert.ok(spots.filter(Boolean).length >= 8, "most find room");
  assertClear(parts, spots, WINDOW);
});

test("a row of parts aligned at their start steps its tags up with no line through any", () => {
  const bounds = { x: 0, y: 0, width: 700, height: 300 };
  const keys = [7, 6, 5, 4, 3, 2, 1].map(i => ({ dot: { x: 40 + i * 60, y: 260 }, above: true, fromDot: true, sizes: [{ width: 150, height: 16 }] }));
  const spots = placeTags(keys, bounds, [{ x: 0, y: 260, width: 700, height: 40 }]);
  assert.equal(spots.filter(Boolean).length, keys.length, "each key is tagged in full");
  assertClear(keys, spots, bounds);
});

test("tags keep off the controls that must stay usable", () => {
  const keep = [{ x: 0, y: 160, width: 400, height: 140 }];
  const parts = [part(200, 150)];
  const spots = placeTags(parts, WINDOW, keep);
  assert.ok(spots[0].box.y + spots[0].box.height <= 160);
  assertClear(parts, spots, WINDOW, keep);
});

test("a leader goes round a kept control where it can, but may leave the one its dot is on", () => {
  const badge = { x: 170, y: 162, width: 60, height: 8 };
  const own = { x: 190, y: 140, width: 20, height: 20 };
  const parts = [part(200, 150)];
  const [spot] = placeTags(parts, WINDOW, [badge, own]);
  assert.ok(!crosses(parts[0].dot, spot.end, badge), "the line runs through the badge");
  assertClear(parts, [spot], WINDOW, [badge, own]);
  const walls = [{ x: 0, y: 120, width: 400, height: 10 }, { x: 0, y: 170, width: 400, height: 10 }];
  const [beyond] = placeTags(parts, WINDOW, [...walls, { x: 0, y: 133, width: 400, height: 34 }]);
  assert.ok(beyond, "crosses where there is no other way");
});

test("a tag shortens where its full size doesn't fit, and goes where neither does", () => {
  const narrow = { x: 0, y: 0, width: 100, height: 300 };
  assert.equal(placeTags([part(50, 150)], narrow)[0].size, 1);
  assert.equal(placeTags([part(20, 150)], { ...narrow, width: 40 })[0], null);
});

test("a part with no room for a label gets a ring, clear of what a tag keeps clear of", () => {
  const ring = { width: 18, height: 18 };
  const narrow = { x: 0, y: 0, width: 60, height: 300 };
  const control = { x: 0, y: 150, width: 60, height: 30 };
  const parts = [part(30, 150, { above: true, ring })];
  const [spot] = placeTags(parts, narrow, [control]);
  assert.equal(spot.size, parts[0].sizes.length);
  assert.equal(spot.box.width, ring.width);
  assertClear(parts, [spot], narrow, [control]);
});

test("every part with a ring has something to press, however crowded", () => {
  const bounds = { x: 0, y: 0, width: 200, height: 80 };
  const ring = { width: 18, height: 18 };
  const keys = [0, 1, 2, 3, 4, 5, 6].map(i => part(20 + i * 26, 60, { above: true, ring }));
  const spots = placeTags(keys, bounds, [{ x: 0, y: 60, width: 200, height: 20 }]);
  spots.forEach((spot, i) => {
    assert.ok(spot, `${i} has nothing to press`);
    const { box } = spot;
    assert.ok(box.x >= 0 && box.x + box.width <= bounds.width && box.y >= 0 && box.y + box.height <= bounds.height, `${i} runs off`);
    spots.forEach((other, j) => assert.ok(j === i || !other || !overlaps(box, other.box), `${i} and ${j} overlap`));
  });
});

test("a row with room for its labels keeps them, however many could stand as rings", () => {
  const ring = { width: 18, height: 18 };
  // The function keys' tags at 1440 px wide, F8 first: each full label's width, then its short one's.
  const widths = [[103, 45], [121, 66], [152, 112], [152, 112], [85, 34], [85, 34], [97, 52]];
  const keys = widths.map((labels, i) => part(49 + (6 - i) * 66, 870,
    { above: true, fromDot: true, ring, sizes: labels.map(width => ({ width, height: 19 })) }));
  const spots = placeTags(keys, { x: 0, y: 0, width: 1440, height: 900 }, [{ x: 0, y: 870, width: 720, height: 30 }]);
  spots.forEach((spot, i) => assert.ok(spot && spot.size < keys[i].sizes.length, `${i} lost its label`));
});

test("a dot sits where its part asks, and moves along the part from another dot", () => {
  const rect = { x: 100, y: 50, width: 200, height: 40 };
  assert.deepEqual(dotOn(rect, [0.5, 0.25], []), { x: 200, y: 60 });
  const moved = dotOn(rect, [0.5, 0.25], [{ x: 205, y: 62 }]);
  assert.equal(moved.y, 60);
  assert.ok(Math.abs(moved.x - 205) >= 24 && moved.x >= rect.x && moved.x <= rect.x + rect.width);
  assert.equal(dotOn({ ...rect, width: 10 }, [0.5, 0.25], [{ x: 105, y: 60 }]), null);
});

test("a card opens under its tag, or over it at the window's foot, inside the window", () => {
  const size = { width: 200, height: 80 };
  const bounds = { x: 0, y: 0, width: 400, height: 300 };
  for (const [x, y] of [[10, 20], [330, 20], [10, 260], [330, 280]]) {
    const tag = { x, y, width: 60, height: 16 };
    const box = { ...cardSpot(tag, size, bounds), ...size };
    assert.ok(box.x >= 0 && box.x + box.width <= 400 && box.y >= 0 && box.y + box.height <= 300, `${x},${y} runs off`);
    assert.ok(!overlaps(box, tag), `${x},${y} covers its tag`);
    assert.equal(box.y > tag.y, y < 200, `${x},${y} opens the wrong way`);
  }
});

const repository = path => new URL("../" + path, import.meta.url);
const commands = readFileSync(repository("TwinPanes/Commands.swift"), "utf8");
const moduleSources = module => {
  const folder = `TwinPanesKit/Sources/${module}/`;
  if (!existsSync(repository(folder))) return "";
  return readdirSync(repository(folder), { recursive: true }).filter(file => file.endsWith(".swift"))
    .map(file => readFileSync(repository(folder + file), "utf8")).join("\n");
};

/** Whether the app still has what a tag names: a class in its module, a command or a script. */
function inTheApp(name) {
  if (name.startsWith("scripts/")) return existsSync(repository(name));
  const [owner, type] = name.split(".");
  if (/^[a-z]/.test(owner)) return commands.includes(`CommandID = "${name}"`);
  return new RegExp(`^[\\w@ ]*\\b(class|struct|enum|actor) ${type}\\b`, "m").test(moduleSources(owner));
}

test("the check for names knows what the app has from what it hasn't", () => {
  for (const name of ["BrowserKit.FileListTableView", "browser.view", "scripts/install-local.sh"]) assert.ok(inTheApp(name), name);
  for (const name of ["BrowserKit.HexView", "NoKit.HexView", "browser.zip", "scripts/release.sh", "TextEditKit.MarkdownView"]) {
    assert.ok(!inTheApp(name), name);
  }
});

test("every class, module, command and script named in X-ray is in the app", () => {
  for (const { id, name, says } of PARTS) {
    assert.ok(inTheApp(name), `${id}: ${name}`);
    assert.doesNotMatch(says, /\b[A-Z][a-z]+[A-Z]\w*|\b[A-Z]{3,}[a-z]\w*/, `${id} names a class outside its name`);
  }
  assert.equal(new Set(PARTS.map(part => part.id)).size, PARTS.length, "ids are unique");
});

test("each part of the window that X-ray shows is tagged", () => {
  const tagged = PARTS.map(part => part.on).join(" ");
  const window = [
    ".segmented", "#left-breadcrumbs", "#left-pane thead", "#left-tbody", "#left-pane .pane-footer",
    ".divider-pill", ".md-view", ".code-viewer", ".card", "#right-tbody", ".editor-gutter", ".editor-textarea",
    ".editor-live-preview", ".hex-off", ".hex-bytes", ".hex-ascii", ".inspector",
    "#fk-f2", "#fk-f3", "#fk-f4", "#fk-f5", "#fk-f6", "#fk-f7", "#fk-f8", "#btn-copy-build",
    "#conflict-modal .modal-sheet", "#prompt-modal .modal-sheet",
  ];
  for (const selector of window) assert.ok(tagged.includes(selector), selector);
});

test("every part says more, and links to the file that has what it names", () => {
  for (const { id, name, details, source } of PARTS) {
    assert.ok(details?.length > 20, `${id} has no details`);
    assert.ok(source && existsSync(repository(source)), `${id}: ${source}`);
    const text = readFileSync(repository(source), "utf8");
    const [owner, type] = name.split(".");
    if (name.startsWith("scripts/")) assert.equal(source, name, id);
    else if (/^[a-z]/.test(owner)) assert.ok(text.includes(`CommandID = "${name}"`), `${id}: ${source}`);
    else {
      assert.ok(source.startsWith(`TwinPanesKit/Sources/${owner}/`), `${id}: ${source}`);
      assert.match(text, new RegExp(`^[\\w@ ]*\\b(class|struct|enum|actor) ${type}\\b`, "m"), `${id}: ${source}`);
    }
  }
});

test("a function key's details give the shortcuts the app binds", () => {
  const keys = PARTS.filter(part => part.name.startsWith("browser."));
  assert.equal(keys.length, 8);
  for (const { id, name, details } of keys) {
    const bound = KEYS[name.replace(/\.(\w)/, (_, first) => first.toUpperCase())];
    const named = details.match(/[⌃⌥⇧⌘]+(?:F\d|\S)|\bF\d\b/g).map(chord => chord.replace(/[.,]$/, ""));
    // Each tag's button is called by its key, but for the one that takes Shift.
    assert.ok(named.includes(id === "new-file" ? "⇧F4" : id.toUpperCase()), `${id} does not name its key`);
    for (const chord of named) assert.ok(bound.includes(chord), `${id}: ${chord} is not bound to ${name}`);
  }
});

test("the tags are gone through in an order that has each part once", () => {
  assert.deepEqual([...TAB_ORDER].sort(), PARTS.map(part => part.id).sort());
});

test("the README is cut where each technical version takes over, keeping every line", () => {
  const parts = readmeParts(GUIDES.README_MD);
  assert.deepEqual(parts.map(part => part.technical.split("\n")[0]), ["## Architecture", "## Limits", "## How it’s built"]);
  assert.equal(parts.map(part => part.readme).join(""), GUIDES.README_MD);
  assert.deepEqual(parts.slice(1).map(part => part.readme.split("\n")[0]), ["## What it does today", "## Main keys"]);
});

test("a README without a version's heading leaves its stretch to the one before", () => {
  const readme = "# Title\n\n## Main keys\n\nNone.\n## Main keys, again\n";
  const parts = readmeParts(readme);
  assert.deepEqual(parts.map(part => part.technical), [VERSIONS[0].technical, VERSIONS[2].technical]);
  assert.equal(parts.map(part => part.readme).join(""), readme);
  assert.deepEqual(readmeParts("Just a line.").map(part => part.readme), ["Just a line."]);
});

const packageManifest = readFileSync(repository("TwinPanesKit/Package.swift"), "utf8");
/** The package's library targets, each with the targets of the package it depends on. */
const targets = new Map([...packageManifest.matchAll(/\.target\(\s*name: "(\w+)"(?:,\s*dependencies: \[([^\]]*)\])?/g)]
  .map(([, name, uses = ""]) => [name, [...uses.matchAll(/(?<![:(] ?)"(\w+)"/g)].map(match => match[1])]));

test("X-ray's modules are the package's, each using what the package gives it", () => {
  // SandboxProbe is a diagnostic of the Debug menu, not a part of the app.
  assert.deepEqual(MODULES.map(module => module.name).sort(), [...targets.keys()].filter(name => name !== "SandboxProbe").sort());
  for (const [i, { name, does, uses }] of MODULES.entries()) {
    assert.deepEqual([...uses].sort(), [...targets.get(name)].sort(), name);
    assert.ok(does.length > 10, name);
    const above = MODULES.slice(0, i).map(module => module.name);
    for (const used of uses) assert.ok(above.includes(used), `${name} comes before ${used}`);
  }
});

test("the map shows each module once, with what it uses, the features on the left", () => {
  const columns = moduleMapHtml().split("</ul>").slice(0, -1)
    .map(column => [...column.matchAll(/<li><b><a [^>]*>(\w+)<\/a><\/b><span>[^<]+<\/span><span class="uses">([^<]+)<\/span><\/li>/g)]);
  assert.deepEqual(columns.map(column => column.map(([, name]) => name)),
    [["BrowserKit", "EditorKit"], ["TextEditKit", "HexViewKit", "WorkspaceKit", "TwinPanesCore"]]);
  for (const [, name, uses] of columns.flat()) {
    const used = targets.get(name);
    if (!used.length) assert.equal(uses, "uses no other module", name);
    else assert.deepEqual(uses.replace(/^uses /, "").split(", ").sort(), [...used].sort(), name);
  }
});

test("each module in the map links to its sources on GitHub", () => {
  const links = [...moduleMapHtml().matchAll(/<a href="([^"]+)" target="_blank" rel="noopener">(\w+)<\/a>/g)];
  assert.equal(links.length, MODULES.length);
  for (const [, href, name] of links) {
    const [, folder] = href.match(/^https:\/\/github\.com\/edudar-dev\/twin-panes\/tree\/main\/(.+)$/);
    assert.equal(folder, `TwinPanesKit/Sources/${name}`);
    assert.ok(existsSync(repository(folder)), folder);
  }
});

test("the map stands beside the window for screen readers to read, unlike the trees it replaces", () => {
  const html = readFileSync(new URL("./public/immersive/index.html", import.meta.url), "utf8");
  const [desk] = html.match(/<div class="desk frame" aria-hidden="true">[\s\S]*?<\/div>/);
  assert.ok(!desk.includes("module-map"));
  assert.match(html, /<section class="module-map swap-xray" id="module-map" aria-label="[^"]+"><\/section>/);
  const styles = readFileSync(new URL("./public/immersive/immersive.css", import.meta.url), "utf8");
  // The trees give way to it, and only where they are shown.
  assert.match(styles, /:root:not\(\[data-xray="off"\]\) \.desk \.gutter \{ opacity: 0; visibility: hidden; \}/);
  const [, treesBelow] = styles.match(/@media \(max-width: (\d+)px\) \{ \.desk \.gutter \{ display: none; \} \}/);
  assert.match(styles, new RegExp(`@media \\(max-width: ${treesBelow}px\\) \\{ \\.module-map \\{ display: none; \\} \\}`));
});

test("every module the technical versions name is in the package", () => {
  const named = VERSIONS.flatMap(({ technical }) => technical.match(/\b\w+Kit\b|\bTwinPanes[A-Z]\w*/g) ?? []);
  assert.ok(named.length >= MODULES.length);
  // AppKit is Apple's, and TwinPanesKit the package that holds the modules.
  for (const name of named) assert.ok(["AppKit", "TwinPanesKit"].includes(name) || targets.has(name), name);
});

/** The number a Swift constant is declared as, written as a number or a product of them. */
function constant(path, name) {
  const source = readFileSync(repository(`TwinPanesKit/Sources/${path}.swift`), "utf8");
  const [, value] = source.match(new RegExp(`static (?:let|var) ${name}(?:: \\w+)? =\\s*([\\d_ *<]+)\\n`)) ?? [];
  assert.ok(value, `${path} has no ${name}`);
  // A shift as a power, which doesn't overflow 32 bits.
  return Function(`return ${value.replaceAll("_", "").replace("<<", "* 2 **")}`)();
}

test("the limits are the app's own", () => {
  const KIB = 1024, MIB = KIB * KIB;
  const limits = VERSIONS[1].technical;
  const mib = (path, name) => `${constant(path, name) / MIB} MiB`;
  const stated = [
    `up to ${mib("TwinPanesCore/TextModeLimits", "fileByteCount")} by default`,
    `(${constant("TwinPanesCore/EditorSettings", "minEditableTextLimitMiB")}–${constant("TwinPanesCore/EditorSettings", "maxEditableTextLimitMiB")} MiB in Settings)`,
    `lines up to ${constant("TwinPanesCore/TextModeLimits", "lineByteCount") / KIB} KiB`,
    `up to ${mib("EditorKit/EditorMode", "syntaxHighlightByteLimit")}`,
    `up to ${mib("TwinPanesCore/StructuredDocument", "maxPrettyBytes")}`,
    `the first ${constant("TwinPanesCore/StructuredDocument", "maxPrefixBytes") / KIB} KiB`,
    `up to ${mib("HexViewKit/HexSelection", "maxBytes")}`,
    `the first ${constant("TwinPanesCore/Searcher", "defaultLimit").toLocaleString("en-US")} matches`,
  ];
  for (const limit of stated) assert.ok(limits.includes(limit), limit);
  assert.equal(constant("TwinPanesCore/TwinPanesCore", "testedFileSizeLimit"), 4 * 2 ** 30);
  assert.match(limits, /4 GB and more/);
});

test("how it's built is how the project is set up", () => {
  const built = VERSIONS[2].technical;
  const settings = readFileSync(repository("Config/Project.xcconfig"), "utf8");
  assert.match(settings, /^SWIFT_VERSION = 6\.0$/m);
  assert.match(settings, /^MACOSX_DEPLOYMENT_TARGET = 15\.0$/m);
  assert.match(settings, /^ARCHS = arm64$/m);
  assert.match(built, /Swift 6/);
  assert.match(built, /macOS 15 or later on Apple silicon/);
  const outside = [...packageManifest.matchAll(/\.package\(url: "[^"]*\/([\w-]+)\.git"/g)].map(match => match[1]);
  assert.deepEqual(outside, ["swift-markdown", "swift-cmark"]);
  for (const name of outside) assert.ok(built.includes(`\`${name}\``), name);
  assert.ok(built.includes("scripts/install-local.sh") && existsSync(repository("scripts/install-local.sh")));
});
