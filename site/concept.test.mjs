// The concept page's files and how the mock reads them.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { GUIDE, HOME, locate, makeDisk, openingName } from "./public/concept/disk.js";
import { bytesOf, formatOf, renderMarkdown } from "./public/concept/files.js";
import * as GUIDES from "./public/concept/guides.js";
import { SHOT_HASHES } from "./public/shot-names.js";
import { SHOT_PATH } from "./shot-store.js";
import { commandFor, KEYS } from "./public/concept/keys.js";
import { markdownPreview, PRETTY, recording } from "./public/formats.js";
import { GUEST_LEDGER_CSV, HOUSEKEEPING_YAML, KEY_CABINET_XML, ROOM_SERVICE_JSON } from "./public/sample-files.js";

const { README_MD } = GUIDES;
const FOLDERS = ["File work", "Quick View", "Editing", "Hex", "Themes and settings", "Under the hood", "Install", "What's next"];
const topLevel = () => makeDisk()[HOME];
const folder = name => topLevel().find(item => item.name === name).children;

test("Quick View lays out the structured formats, whatever the case of the extension", () => {
  const names = ["a.json", "b.CSV", "c.tsv", "d.yaml", "e.yml", "f.xml", "g.toml", "h.plist"];
  assert.deepEqual(names.map(formatOf), ["json", "csv", "tsv", "yaml", "yaml", "xml", "toml", "xml"]);
  assert.equal(formatOf("TwinPanes.entitlements"), "xml", "a property list");
  for (const name of ["README.md", "Tape.wav", "json", "a.constructor"]) assert.equal(formatOf(name), undefined, name);
});

test("a file's bytes are its own, or its text as UTF-8", () => {
  const tape = recording();
  assert.ok(bytesOf({ bytes: tape }) === tape, "no copy is made");
  assert.deepEqual([...bytesOf({ content: "é" })], [0xc3, 0xa9]);
});

test("the mock's Markdown has real headings and links only to web addresses", () => {
  const html = renderMarkdown("# Title\n\n[site](https://example.com/?a=1&b=\"2) [bad](javascript:alert) <img>");
  assert.match(html, /<h1>Title<\/h1>/);
  assert.match(html, /<a href="https:\/\/example\.com\/\?a=1&#38;b=&#34;2">site<\/a>/);
  assert.match(html, /<u>bad<\/u> &#60;img&#62;/);
  assert.doesNotMatch(html, /javascript:|<img/);
});

test("the mock's Markdown has tables, its own images and links to files on the disk", () => {
  const html = renderMarkdown("| Key | Does |\n|---|---|\n| `F5` | [Copy](File%20work/) |\n\n![A \"hex\" view](/hex.jpg)");
  assert.match(html, /<table><tr><th>Key<\/th><th>Does<\/th><\/tr><tr><td><code>F5<\/code><\/td>/);
  assert.match(html, /<a href="#" data-disk-path="File%20work\/">Copy<\/a>/);
  assert.match(html, /<img src="\/hex\.jpg" alt="A &#34;hex&#34; view">/);
});

/** Every tag the preview may write, with what each of its attributes may hold. */
const PREVIEW_TAGS = {
  a: { href: /^(#|https:\/\/.*)$/, "data-disk-path": /./ },
  img: { src: new RegExp(`^\\/[\\w-]+\\.(?:jpg|png|webp)$|${SHOT_PATH.source}`), alt: /./, loading: /^lazy$/, width: /^\d+$/, height: /^\d+$/ },
  picture: { "data-shot": /./ }, source: { media: /./, srcset: SHOT_PATH },
  b: { class: /^box( done)?$/ }, li: { class: /^task$/ },
  ...Object.fromEntries(["h1", "h2", "h3", "h4", "h5", "h6", "p", "ul", "ol", "table", "tr", "th", "td", "blockquote", "pre", "code", "strong", "em", "del", "u", "hr"].map(tag => [tag, {}])),
};

/** Fails if the HTML holds anything the preview doesn't write itself; a `<` from the text is escaped. */
function assertHarmless(html, source) {
  for (const [tag, closing, name, rest] of html.matchAll(/<(\/?)([^\s>\/]*)([^>]*)>?/g)) {
    assert.ok(Object.hasOwn(PREVIEW_TAGS, name), `${source} wrote ${tag}`);
    const attributes = [...rest.matchAll(/ ([\w-]+)="([^"]*)"/g)];
    assert.equal(attributes.map(([all]) => all).join(""), closing ? "" : rest, `${source} wrote ${tag}`);
    for (const [, attribute, value] of attributes) assert.match(value, PREVIEW_TAGS[name][attribute] ?? /(?!)/, `${source} wrote ${tag}`);
  }
}

test("editing a Markdown file can't inject HTML, a script link or a load from another site", () => {
  const hostile = [
    "<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "[x](javascript:alert)", "[x](JaVaScRiPt:alert)",
    "[x](data:text/html,<script>)", "[x](vbscript:x)", "[x](//evil.example/)", "[x](\\\\evil.example)", "[x](\"onmouseover=\"alert)",
    "[x](https://a\"onmouseover=\"alert)", "[<img src=x>](File%20work/)", "![x](javascript:alert)",
    "![x](https://evil.example/track.gif)", "![x](//evil.example/track.gif)", "![x](/a.jpg?to=evil)", "![x](data:image/png;base64,AA)",
    "![\" onerror=\"alert(1)](/hex.jpg)", "![x](/hex.jpg\"onerror=\"alert)", "[![x](/hex.jpg)](javascript:alert)",
    "```\n</pre><script>alert(1)</script>\n```", "# <iframe>", "> <svg onload=alert(1)>", "- [ ] <object>",
    "| <a href=javascript:x> |\n|---|\n| <form> |", "`<style>` **<base>** *<meta>* ~~<link>~~",
  ];
  for (const source of hostile) {
    const html = renderMarkdown(source);
    assertHarmless(html, source);
    assert.doesNotMatch(html, /(src|href)="(?!#"|https:\/\/|\/[\w-]+\.)/, source);
  }
});

test("the preview tag rules accept hashed screenshot addresses and reject any other", () => {
  const readmeHtml = renderMarkdown(README_MD);
  assert.match(readmeHtml, /<picture data-shot="hex"><source media="[^"]+" srcset="\/shots\/hex-indigo-dark\.[0-9a-f]{16}\.webp"><img loading="lazy" src="\/shots\/hex-indigo-light\.[0-9a-f]{16}\.webp"/);
  assertHarmless(readmeHtml, "README.md");

  const single = renderMarkdown("![Hex view](/shots/hex-indigo-dark.webp)");
  assert.match(single, /<picture data-shot="hex">/);
  assertHarmless(single, "screenshot markdown");

  const rejected = [
    "/shots/hex-indigo-dark.webp",
    "/shots/hex-indigo-dark.0123456789abcdef.webp?to=evil",
    "/shots/hex-indigo-dark.0123456789abcde.webp",
    "/shots/hex-indigo-dark.0123456789abcdef0.webp",
    "/shots/hex-indigo-dark.0123456789abcdeg.webp",
    "/shots/hex-nope-dark.undefined.webp",
    "/shots/other.0123456789abcdef.webp",
    "/shots/../hex.jpg",
    "https://evil.example/shots/hex-indigo-dark.0123456789abcdef.webp",
    "//evil.example/shots/hex-indigo-dark.0123456789abcdef.webp",
  ];
  for (const url of rejected) {
    assert.throws(() => assertHarmless(`<img src="${url}" alt="x">`, url), assert.AssertionError, `img.src: ${url}`);
    assert.throws(() => assertHarmless(`<source srcset="${url}">`, url), assert.AssertionError, `source.srcset: ${url}`);
  }
});

test("a link leads to a folder, or to a file in one, on the disk", () => {
  const disk = makeDisk();
  assert.deepEqual(locate(disk, [HOME], "Quick%20View/"), { path: [HOME, "Quick View"] });
  assert.deepEqual(locate(disk, [HOME], "Editing/Trail%20Notes.md"), { path: [HOME, "Editing"], name: "Trail Notes.md" });
  assert.deepEqual(locate(disk, [HOME, "Editing"], "Trail%20Notes.md"), { path: [HOME, "Editing"], name: "Trail Notes.md" });
  for (const link of ["", "Nowhere/", "Editing/Nothing.txt", "README.md/x", "%E0%A4%A", "../README.md"]) {
    assert.equal(locate(disk, [HOME], link), null, link);
  }
  disk[HOME] = disk[HOME].filter(item => item.name !== "Hex");
  assert.equal(locate(disk, [HOME], "Hex/"), null, "a folder that was moved away");
  assert.equal(locate(disk, [HOME, "Hex"], "Tape%200224%201130.wav"), null);
});

test("the current site's Markdown preview keeps its own heading and link tags", () => {
  assert.equal(markdownPreview("# A [b](https://example.com)"), '<div class="h1">A <u>b</u></div>');
  assert.equal(markdownPreview("![c](/hex.jpg)"), "<p>!<u>c</u></p>");
});

test("the top level is the README, then a folder for each feature", () => {
  assert.deepEqual(topLevel().map(item => item.name), ["README.md", ...FOLDERS]);
});

test("each folder has a guide with a try-it step, and something else to open", () => {
  for (const name of FOLDERS) {
    const guide = folder(name).find(item => item.name === GUIDE);
    assert.match(guide?.content ?? "", /^# .+/, name);
    assert.match(guide.content, /^## Try it$/m, name);
    assert.ok(folder(name).length > 1, name);
  }
});

test("every file a guide names is in its folder", () => {
  const named = /`([^`]+\.(?:app|csv|entitlements|json|log|md|swift|txt|wav|xml|yaml))`/g;
  for (const name of FOLDERS) {
    const names = folder(name).map(item => item.name);
    for (const [, file] of folder(name)[0].content.matchAll(named)) assert.ok(names.includes(file), `${name}: ${file}`);
  }
});

test("opening a folder selects its guide, wherever it sorts", () => {
  for (const name of FOLDERS) assert.equal(openingName(folder(name).toReversed()), GUIDE, name);
  assert.equal(openingName(topLevel()), "README.md");
  assert.equal(openingName([{ name: "a.txt" }, { name: GUIDE }]), GUIDE);
  assert.equal(openingName([{ name: "docs", type: "dir" }, { name: "README.md" }]), "README.md");
  assert.equal(openingName([{ name: GUIDE, type: "dir" }, { name: "b.txt" }]), GUIDE, "no guide: the first item");
  assert.equal(openingName([{ name: "a.txt" }, { name: "b.txt" }]), "a.txt");
  assert.equal(openingName([]), undefined);
});

test("Quick View's samples are the current site's, and are laid out and colored", () => {
  const samples = Object.fromEntries(folder("Quick View").slice(1).map(file => [formatOf(file.name), file.content]));
  assert.deepEqual(samples, { csv: GUEST_LEDGER_CSV, yaml: HOUSEKEEPING_YAML, xml: KEY_CABINET_XML, json: ROOM_SERVICE_JSON });
  // XML takes a browser's parser.
  for (const format of ["json", "csv", "yaml"]) assert.match(PRETTY[format](samples[format]), /<i class="/, format);
});

test("File work has a TOML and a CSV file to show laid out and colored", () => {
  const files = Object.fromEntries(folder("File work").map(file => [formatOf(file.name), file.content]));
  for (const format of ["toml", "csv"]) assert.match(PRETTY[format](files[format]), /<i class="/, format);
  assert.match(PRETTY.toml(files.toml), /<i class="h">\[desk\]<\/i>/, "a table header is bold, not tinted");
  const shown = PRETTY.toml('# <a>\n[desk]\nopen = true\nrooms = 40\nname = "<b>"');
  assert.doesNotMatch(shown, /<[ab]>/, "what is in the file stays text");
  assert.equal(shown.replace(/<\/?i[^>]*>/g, ""), "# &#60;a&#62;\n[desk]\nopen = true\nrooms = 40\nname = &#34;&#60;b&#62;&#34;");
});

test("the settings file holds the app's own keys, under its bundle identifier", () => {
  const read = path => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
  const [settings] = folder("Themes and settings").filter(file => file.name.endsWith(".plist"));
  const identifier = read("Config/TwinPanes.xcconfig").match(/^PRODUCT_BUNDLE_IDENTIFIER = (\S+)/m)[1];
  assert.equal(settings.name, `${identifier}.plist`);
  const stored = Object.fromEntries([...settings.content.matchAll(/<key>([^<]+)<\/key>\s*<(?:string|real)>([^<]+)</g)].map(m => m.slice(1)));
  const keys = [...read("TwinPanesKit/Sources/TwinPanesCore/EditorPreferences.swift").matchAll(/static let \w+Key = "([^"]+)"/g)].map(m => m[1]);
  for (const key of Object.keys(stored)) assert.ok(keys.includes(key), key);
  const themes = read("TwinPanesKit/Sources/TwinPanesCore/AppTheme.swift");
  for (const value of [stored["app.theme"], stored["app.appearance"]]) assert.match(themes, new RegExp(`case ${value}\\b`));
});

test("the recording is a real WAV file", () => {
  const tape = folder("Hex").find(item => item.name.endsWith(".wav"));
  const text = (from, to) => String.fromCharCode(...bytesOf(tape).subarray(from, to));
  assert.deepEqual([text(0, 4), text(8, 16), text(36, 40)], ["RIFF", "WAVEfmt ", "data"]);
  assert.equal(new DataView(bytesOf(tape).buffer).getUint32(0x18, true), 44100);
});

test("a UTF-16 file has a byte order mark and two bytes a character", () => {
  assert.deepEqual([...bytesOf({ content: "Aé", encoding: "UTF-16 LE" })], [0xff, 0xfe, 0x41, 0, 0xe9, 0]);
});

const appSource = path => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

test("Under the hood shows the app's own entitlements and code", () => {
  const shown = name => folder("Under the hood").find(file => file.name === name).content;
  assert.equal(shown("TwinPanes.entitlements"), appSource("Config/TwinPanes.entitlements"));
  const excerpts = {
    "LargeTextLimits.swift": "TwinPanesCore/LargeTextLimits.swift",
    "VirtualTextView.swift": "TextEditKit/VirtualTextView.swift",
    "FunctionKeyBar.swift": "WorkspaceKit/UI/FunctionKeyBar.swift",
  };
  for (const [name, path] of Object.entries(excerpts)) {
    const source = appSource(`TwinPanesKit/Sources/${path}`);
    for (const line of shown(name).split("\n").filter(line => !line.trim().startsWith("//"))) assert.ok(source.includes(line), `${name}: ${line}`);
  }
});

/** What the README's links and images point at. */
const targets = pattern => [...README_MD.matchAll(pattern)].map(match => match[1]);

test("the README's links open every folder, and whatever else they name", () => {
  const disk = makeDisk();
  const found = targets(/(?<!!)\[[^\]]+\]\((?!https:)([^)\s]+)\)/g).map(link => {
    const target = locate(disk, [HOME], link);
    assert.ok(target, link);
    return target;
  });
  const listed = found.filter(target => target.name === undefined).map(target => target.path[1]);
  assert.deepEqual([...new Set(listed)].sort(), [...FOLDERS].sort());
});

test("the README's screenshots are the site's own files, the three views in Indigo", () => {
  const images = targets(/!\[[^\]]+\]\(([^)\s]+)\)/g);
  for (const image of ["panels", "quick", "hex"].map(view => `/shots/${view}-indigo-dark.webp`)) assert.ok(images.includes(image), image);
  // A screenshot is named without its hash, which the page adds.
  for (const image of images) {
    const [, shot] = image.match(/^\/shots\/([\w-]+)\.webp$/) ?? [];
    assert.ok(shot ? shot in SHOT_HASHES : existsSync(new URL(`./public${image}`, import.meta.url)), image);
  }
  assert.equal([...renderMarkdown(README_MD).matchAll(/<img /g)].length, images.length);
});

/** The app's key bindings as they're written for a reader, by command. */
function defaultKeys() {
  const symbols = { control: "⌃", option: "⌥", shift: "⇧", command: "⌘" };
  const arrows = { Up: "↑", Down: "↓", Left: "←", Right: "→" };
  const named = [[/function\((\d+)\)/, m => `F${m[1]}`], [/^\.tab$|^KeyChord\("\\t"/, () => "Tab"], [/^\.returnKey$/, () => "Return"],
    [/\\u\{7f\}/, () => "⌫"], [/NS(Up|Down|Left|Right)ArrowFunctionKey/, m => arrows[m[1]]], [/^KeyChord\("([^"\\])"/, m => m[1].toUpperCase()]];
  const keys = new Map();
  for (const [, chord, id] of appSource("TwinPanes/Commands.swift").matchAll(/registry\.bind\(\s*([\s\S]*?),\s*to: \.(\w+)/g)) {
    const found = named.find(([pattern]) => pattern.test(chord));
    if (!found) continue;
    const held = chord.replace("controlCommand", ".control, .command");
    const modifiers = Object.entries(symbols).filter(([name]) => new RegExp(`[[ ]\\.${name}\\b`).test(held)).map(([, symbol]) => symbol);
    keys.set(id, [...keys.get(id) ?? [], modifiers.join("") + found[1](found[0].exec(chord))]);
  }
  return keys;
}

test("the README's table of keys is the app's default bindings", () => {
  const commands = {
    "View": "browserView", "Edit": "browserEdit", "Rename": "browserRename", "Copy to the other panel": "browserCopyToOtherPanel",
    "Move to the other panel": "browserMoveToOtherPanel", "New folder": "browserNewFolder", "Move to Trash": "browserTrash",
    "Delete permanently": "browserDeletePermanently", "New file": "browserNewFile", "Open": "browserOpen", "Go up a folder": "browserParent",
    "Switch panels": "switchPanel", "Show as bytes": "editorModeHex", "Show as text": "editorModeText",
    "New tab": "newBrowserTab", "Preview pane": "togglePreviewPane", "Settings": "settings",
  };
  const section = README_MD.split("\n## Main keys\n")[1]?.split("\n## ")[0] ?? "";
  const [, , ...rows] = section.split("\n").filter(line => line.startsWith("|"))
    .map(line => line.split("|").slice(1, -1).map(cell => cell.trim()));
  assert.deepEqual(rows.map(([action]) => action), Object.keys(commands));
  const keys = defaultKeys();
  for (const [action, ...cells] of rows) {
    for (const cell of cells.filter(Boolean)) {
      const key = cell.replace(/`/g, "");
      assert.ok(keys.get(commands[action])?.includes(key), `${action}: ${key} is not among ${keys.get(commands[action])}`);
    }
  }
});

const sorted = keys => [...new Set(keys)].sort();

test("the mock answers each of its commands with exactly the app's default bindings", () => {
  const app = defaultKeys();
  const commands = [
    "browserView", "browserEdit", "browserRename", "browserCopyToOtherPanel", "browserMoveToOtherPanel",
    "browserNewFolder", "browserNewFile", "browserTrash", "browserOpen", "browserParent", "switchPanel", "editorModeText", "editorModeHex",
  ];
  assert.deepEqual(Object.keys(KEYS).sort(), commands.sort());
  for (const [command, keys] of Object.entries(KEYS)) assert.deepEqual(sorted(keys), sorted(app.get(command)), command);
});

/** A key press as a browser reports it, with the held keys named in `held`. */
const press = (key, held = "") => Object.fromEntries([["key", key],
  ...["ctrl", "alt", "shift", "meta"].map(name => [`${name}Key`, held.split(" ").includes(name)])]);

test("a key press is read as the app reads the chord, modifiers and all", () => {
  assert.equal(commandFor(press("h", "ctrl meta")), "editorModeHex");
  assert.equal(commandFor(press("t", "ctrl meta")), "editorModeText");
  assert.equal(commandFor(press("N", "shift meta")), "browserNewFolder");
  assert.equal(commandFor(press("Backspace", "meta")), "browserTrash");
  assert.equal(commandFor(press("Backspace")), "browserParent");
  assert.equal(commandFor(press("Tab", "shift")), "switchPanel");
  assert.equal(commandFor(press("Enter")), "browserOpen");
  assert.equal(commandFor(press("ArrowUp", "meta")), "browserParent");
  assert.equal(commandFor(press("F5")), "browserCopyToOtherPanel");
  assert.equal(commandFor(press("F4", "shift")), "browserNewFile");
});

test("keys that the app doesn't bind do nothing", () => {
  for (const [key, held] of [["h"], ["H", "shift"], ["j"], ["k"], ["2", "meta"], ["2", "ctrl"], ["h", "meta"], ["F8", "shift"],
    ["F5", "alt"], ["Enter", "shift"], ["Backspace", "alt meta"], ["ArrowDown"]]) {
    assert.equal(commandFor(press(key, held)), undefined, `${held ?? ""} ${key}`);
  }
});

/** Everything the concept writes that could name a key. */
const conceptText = () => [...["index.html", "concept.js"].map(name => appSource(`site/public/concept/${name}`)), ...Object.values(GUIDES)].join("\n");

test("every key the mock or its files name is one of the app's default bindings", () => {
  // Undo is the system's own, so the app's catalog doesn't bind it.
  const bound = new Set([...[...defaultKeys().values()].flat(), "⌘Z"]);
  const chords = conceptText().match(/[⌃⌥⇧⌘]+(?:F\d+|[A-Z0-9⌫↑↓←→,])|\bF\d+\b/g);
  assert.ok(chords.length > 20);
  for (const chord of chords) assert.ok(bound.has(chord), chord);
  // A key named on its own, as `H` was, has no chord to match.
  for (const [, key] of Object.values(GUIDES).join("\n").matchAll(/`([A-Z0-9]|Return|Tab|⌫)`/g)) assert.ok(bound.has(key), key);
});

test("each button names a key of the command it runs", () => {
  const page = appSource("site/public/concept/index.html");
  const functionKeys = { 2: "browserRename", 3: "browserView", 4: "browserEdit", 5: "browserCopyToOtherPanel",
    6: "browserMoveToOtherPanel", 7: "browserNewFolder", 8: "browserTrash" };
  const bar = [...page.matchAll(/id="fk-f(\d)"><span class="fkey-num">([^<]+)</g)];
  assert.deepEqual(bar.map(([, number]) => number), Object.keys(functionKeys));
  for (const [, number, key] of bar) assert.ok(KEYS[functionKeys[number]].includes(key), key);
  assert.ok(KEYS.browserNewFile.includes(/id="fk-new-file"><span class="fkey-num">([^<]+)</.exec(page)?.[1]));
  const modes = { preview: "browserView", hex: "editorModeHex", edit: "browserEdit" };
  const toolbar = [...page.matchAll(/data-mode="(\w+)">[^<]*<span class="kbd">([^<]+)</g)];
  assert.deepEqual(toolbar.map(([, mode]) => mode), Object.keys(modes));
  for (const [, mode, key] of toolbar) assert.ok(KEYS[modes[mode]].includes(key), `${mode}: ${key}`);
});

// A parser's tree, as far as the XML layout reads it.
const element = (tagName, ...childNodes) => ({
  nodeType: 1, tagName, attributes: [], childNodes, children: childNodes.filter(node => node.nodeType === 1),
  textContent: childNodes.filter(node => node.nodeType !== 8).map(node => node.textContent).join(""),
});
const comment = data => ({ nodeType: 8, data, textContent: data });
const chars = textContent => ({ nodeType: 3, textContent });

test("laid out XML keeps its comments and whatever stands before the root", () => {
  const root = element("plist", chars("\n  "), comment(" why "), element("key", chars("a")), element("true"));
  globalThis.DOMParser = class {
    parseFromString() { return { documentElement: root, querySelector: () => null }; }
  };
  try {
    const shown = PRETTY.xml("<!DOCTYPE plist>\n<plist/>").replace(/<\/?i[^>]*>/g, "");
    assert.equal(shown, "&#60;!DOCTYPE plist&#62;\n&lt;plist&gt;\n  &#60;!-- why --&#62;\n  &lt;key&gt;a&lt;/key&gt;\n  &lt;true/&gt;\n&lt;/plist&gt;");
  } finally {
    delete globalThis.DOMParser;
  }
});

test("the concept has no dial and plays no sound, as the app has neither", () => {
  for (const name of ["index.html", "concept.js", "concept.css", "disk.js", "files.js", "guides.js", "keys.js", "transfer.js", "xray.js"]) {
    assert.doesNotMatch(appSource(`site/public/concept/${name}`), /\bdial(?!og)|AudioContext|createOscillator|binaural|\bcraft\b|detent|\bpan(FromX)?\b/i, name);
  }
});

test("a narrow preview keeps a drawing's lines and lets a wide table scroll", async () => {
  const { SPECS } = await import("./public/concept/specs.js");
  const { renderMarkdown } = await import("./public/concept/files.js");
  assert.match(renderMarkdown(SPECS["Architecture.md"]), /<pre class="drawing">┌/);
  assert.match(renderMarkdown("```\ngit clone\n```"), /<pre>git clone/);
  const css = readFileSync(new URL("./public/concept/concept.css", import.meta.url), "utf8");
  assert.match(css, /\.md-view pre\.drawing \{[^}]*white-space: pre;[^}]*overflow-x: auto;/);
  assert.match(css, /\.md-view table \{[^}]*display: block;[^}]*overflow-x: auto;/);
});
