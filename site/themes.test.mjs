// Holds the page's themes to the app's: the same ones, in menu order, in the same colors.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";
import { landingPage } from "./page.js";
import { README_MD, THEMES_MD } from "./public/concept/guides.js";

const read = path => readFileSync(new URL(path, import.meta.url), "utf8");
const app = path => read("../TwinPanesKit/Sources/" + path);
const theming = app("TwinPanesCore/AppTheme.swift");
const palettes = app("TwinPanesCore/ThemePalette+CalmThemes.swift") + theming;
const preview = app("TextEditKit/Resources/markdown-preview.css");
const css = read("./public/themes.css");

/** The cases of `enum AppTheme` with their menu names, in menu order: that of `allCases`. */
const appThemes = () => {
  const body = theming.slice(theming.indexOf("enum AppTheme"), theming.indexOf("struct ThemeSyntaxColors"));
  const names = Object.fromEntries([...body.matchAll(/case \.(\w+): "([^"]+)"/g)].map(([, id, name]) => [id, name]));
  return [...body.matchAll(/^ +case (\w+)$/gm)].map(([, id]) => [id, names[id]]);
};
/** The page calls High Contrast "contrast". */
const onSite = id => id === "highContrast" ? "contrast" : id;

const POLARITIES = ["light", "dark"];
/** The page's variable for each of the app's color roles. */
const VARIABLES = {
  bg: "background", alt: "alternateBackground", chrome: "gutterBackground", gutter: "gutterText",
  ink: "text", dim: "secondaryText", sel: "selection", "sel-ink": "selectionText", idle: "unfocusedSelection",
  accent: "accent", mod: "modifiedBytes", hit: "findHighlight",
  k: "key", s: "string", n: "number", w: "keyword", t: "tag", c: "comment"
};
/** The app paints a find match in Hex at this opacity, as a two-digit hex alpha. */
const HIT_ALPHA = "99";

function swiftColors(id, polarity) {
  const palette = palettes.slice(palettes.indexOf(`static let ${id} = ThemePalette(`));
  const from = palette.indexOf(`${polarity}: ThemeSurfaceColors(`);
  const surface = palette.slice(from, palette.indexOf("header:", from) + 80);
  return Object.fromEntries([...surface.matchAll(/(\w+): EditorRGBColor\(hex: 0x([0-9A-F]{6})\)/g)]
    .map(([, role, hex]) => [role, "#" + hex.toLowerCase()]));
}

const declarations = (selector, source = css) => {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const block = source.match(new RegExp(`^${escaped} \\{([^}]*)\\}`, "m"));
  assert.ok(block, selector);
  return Object.fromEntries([...block[1].matchAll(/--([\w-]+):\s*([^;]+);/g)].map(([, name, value]) => [name, value.trim()]));
};

/** A call's arguments: its parts between the commas that no inner parentheses hold. */
const parts = args => {
  let depth = 0;
  return args.split("").reduce((list, c) => {
    depth += c === "(" ? 1 : c === ")" ? -1 : 0;
    if (c === "," && depth === 0) list.push("");
    else list[list.length - 1] += c;
    return list;
  }, [""]).map(part => part.trim());
};
/** A hex color as red, green, blue and opacity. */
const channels = hex => [1, 3, 5, 7].map(i => parseInt(hex.slice(i, i + 2) || "ff", 16));
const toHex = list => "#" + list.map(v => Math.round(v).toString(16).padStart(2, "0")).join("").replace(/^(.{6})ff$/, "$1");

/** color-mix() in sRGB, which weighs each color by its opacity. */
function mix(first, second, share) {
  const [a, b] = [channels(first), channels(second)];
  const alpha = (a[3] * share + b[3] * (1 - share)) / 255;
  return toHex([...[0, 1, 2].map(i => alpha ? (a[i] * a[3] * share + b[i] * b[3] * (1 - share)) / 255 / alpha : 0), alpha * 255]);
}

/** What a color variable comes to under a theme, following var(), light-dark() and color-mix(). */
function resolve(vars, value, polarity) {
  const call = value.match(/^(var|light-dark|color-mix)\((.*)\)$/);
  if (value === "transparent") return "#00000000";
  if (!call) return value.replace(/^#(\w)(\w)(\w)$/, "#$1$1$2$2$3$3").toLowerCase();
  if (call[1] === "var") return resolve(vars, vars[call[2].slice(2)], polarity);
  const args = parts(call[2]);
  if (call[1] === "light-dark") return resolve(vars, args[polarity === "light" ? 0 : 1], polarity);
  const [, first, share] = args[1].match(/^(.*) ([\d.]+)%$/);
  return mix(resolve(vars, first, polarity), resolve(vars, args[2], polarity), share / 100);
}

const siteColors = id => ({
  ...declarations(".skin"), ...declarations(".skin:not([data-theme=system])"),
  ...declarations(`.skin[data-theme=${onSite(id)}]`)
});

test("the picker and the cards offer the app's themes in menu order", () => {
  const html = landingPage(), themes = appThemes();
  const picker = [...html.matchAll(/name="theme" value="(\w+)"[^>]*><label[^>]*>([^<]+)</g)].map(m => [m[1], m[2]]);
  const cards = [...html.matchAll(/data-pick="(\w+)"[^>]*><strong>([^<]+)</g)].map(m => [m[1], m[2]]);
  const expected = themes.map(([id, name]) => [onSite(id), name]);
  assert.deepEqual(picker, expected);
  assert.deepEqual(cards, expected);
  const count = ["Six", "Seven", "Eight", "Nine", "Ten"][themes.length - 6];
  assert.match(html, new RegExp(`<h2>${count} themes, light and dark</h2>`));
});

test("the page opens in Indigo everywhere a theme shows, before any script runs", () => {
  const html = landingPage();
  const checked = [...html.matchAll(/name="theme" value="(\w+)"[^>]* checked>/g)].map(m => m[1]);
  const pressed = [...html.matchAll(/data-pick="(\w+)" aria-pressed="true"/g)].map(m => m[1]);
  assert.deepEqual(checked, ["indigo"]);
  assert.deepEqual(pressed, ["indigo"]);
  // The cards' swatches each show their own theme; everything else follows the choice.
  const shown = [...html.matchAll(/class="(?!skin duo")[^"]*"[^>]* data-theme="(\w+)"/g)].map(m => m[1]);
  assert.ok(shown.length > 0);
  assert.deepEqual([...new Set(shown)], ["indigo"]);
});

test("each named theme has the app's colors in Light and Dark", () => {
  for (const [id] of appThemes().filter(([id]) => id !== "system")) {
    const vars = siteColors(id);
    for (const polarity of POLARITIES) {
      const colors = swiftColors(id, polarity);
      for (const [name, role] of Object.entries(VARIABLES)) {
        const expected = colors[role] + (name === "hit" ? HIT_ALPHA : "");
        assert.equal(resolve(vars, `var(--${name})`, polarity), expected, `${id} ${polarity} --${name}`);
      }
    }
  }
});

test("each named theme's Markdown preview has the app's link, rule and fill colors", () => {
  for (const [id] of appThemes().filter(([id]) => id !== "system")) {
    const vars = siteColors(id);
    const blocks = [...preview.matchAll(new RegExp(`data-tp-theme="${id}"\\] \\{([^}]*)\\}`, "g"))];
    assert.equal(blocks.length, POLARITIES.length, id);
    POLARITIES.forEach((polarity, i) => {
      for (const [name, property] of [["md-link", "link"], ["md-border", "border"], ["md-surface", "surface"]]) {
        const expected = blocks[i][1].match(new RegExp(`--${property}: (#\\w+)`))[1];
        assert.equal(resolve(vars, `var(--${name})`, polarity), expected, `${id} ${polarity} --${name}`);
      }
    });
  }
});

test("System colors syntax as the app does", () => {
  const source = app("WorkspaceKit/StructuredSyntaxPalette.swift");
  const vars = declarations(".skin");
  const shades = [...source.matchAll(/case \.(\w+)[^:]*: shades = \(0x(\w{6}), 0x(\w{6})\)/g)];
  assert.equal(shades.length, 5);
  for (const [, kind, light, dark] of shades) {
    const name = Object.keys(VARIABLES).find(key => VARIABLES[key] === kind);
    assert.equal(resolve(vars, `var(--${name})`, "light"), "#" + light.toLowerCase(), kind);
    assert.equal(resolve(vars, `var(--${name})`, "dark"), "#" + dark.toLowerCase(), kind);
  }
});

test("the concept counts the app's themes and names each one", () => {
  const count = { 8: "Eight", 9: "Nine", 10: "Ten" }[appThemes().length];
  for (const text of [README_MD, THEMES_MD]) {
    assert.ok(text.includes(`${count} themes`), `${count} themes`);
    for (const [, name] of appThemes()) assert.ok(text.includes(name), name);
  }
});

const conceptCss = read("./public/concept/concept.css");
/** The concept's stylesheet but for the X-ray, which keeps its blueprint colors in every theme. */
const themedCss = conceptCss.slice(0, conceptCss.indexOf("8. X-RAY")) + conceptCss.slice(conceptCss.indexOf("9. MODALS & TOASTS"));

test("the concept page takes its colors from the app's themes, not from copies", () => {
  const html = read("./public/concept/index.html");
  assert.match(html, /<html [^>]*class="skin" data-theme="indigo"/);
  assert.match(html, /href="\/themes\.css"[\s\S]*href="\/concept\/concept\.css"/);
  for (const name of [...Object.keys(VARIABLES), "line", "md-link", "md-surface", "md-border"]) {
    assert.doesNotMatch(themedCss, new RegExp(`(^|[{;])\\s*--${name}:`, "m"), `--${name} is the theme's`);
  }
  assert.doesNotMatch(themedCss, /(^|[{;])\s*color:\s*var\(--(accent|tint)\)/m, "text takes the -ink variant");
  // Black is for shadows, masks and dimming; the three window buttons are the same in every theme.
  const own = themedCss.replace(/^\.tl-\w+ \{.*$/gm, "").replace(/#000\b|rgba?\(0[, ]+0[, ]+0\b[^)]*\)/g, "");
  assert.doesNotMatch(own + read("./public/concept/concept.js"), /#[0-9a-fA-F]{3,8}\b(?![-\w])|\b(rgba?|hsl|oklch)\(/);
});

/** WCAG's least contrast for text. */
const READABLE = 4.5;
/** Each color the concept writes text in, with the backgrounds it writes it on. */
const WRITING = {
  "text-primary": ["bg-ground", "bg-surface", "bg-elevated", "alt", "tint-dim"],
  "text-muted": ["bg-ground", "bg-surface", "alt"],
  "sel-ink": ["sel"],
  gutter: ["bg-ground", "bg-surface"],
  "accent-ink": ["bg-ground", "bg-surface", "accent-dim"],
  "tint-ink": ["bg-ground", "bg-surface", "alt", "tint-dim", "md-surface"],
  bg: ["accent-fill", "accent-ink"],
  k: ["bg-ground"], s: ["bg-ground"], n: ["bg-ground"], w: ["bg-ground"], t: ["bg-ground"], c: ["bg-ground"]
};

/** WCAG relative luminance. */
const luminance = list => [0.2126, 0.7152, 0.0722].reduce((sum, weight, i) => {
  const c = list[i] / 255;
  return sum + weight * (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
}, 0);
const contrast = (a, b) => {
  const [low, high] = [luminance(channels(a)), luminance(channels(b))].sort((x, y) => x - y);
  return (high + 0.05) / (low + 0.05);
};

/** Fails where a color the concept writes text in is too faint on a background of its. */
function assertReadable(vars, polarity, theme) {
  const color = name => resolve(vars, `var(--${name})`, polarity);
  for (const [ink, backgrounds] of Object.entries(WRITING)) {
    for (const background of backgrounds) {
      // A translucent tint lies on a header.
      const [red, green, blue, alpha] = channels(color(background));
      const shown = mix(toHex([red, green, blue]), color("bg-surface"), alpha / 255);
      const ratio = contrast(color(ink), shown);
      assert.ok(ratio >= READABLE, `${theme} ${polarity}: --${ink} on --${background} is ${ratio.toFixed(2)}`);
    }
  }
}

test("the concept's text is readable in every theme, Light and Dark", () => {
  const roles = declarations(":root, .wipe", conceptCss);
  for (const [id] of appThemes()) {
    const theme = id === "system" ? declarations(".skin") : siteColors(id);
    for (const polarity of POLARITIES) assertReadable({ ...theme, ...roles }, polarity, id);
  }
});

test("the X-ray's blueprint colors are readable", () => {
  const blueprint = declarations('.skin[data-xray]:not([data-xray="off"])', conceptCss);
  assertReadable({ ...declarations(".skin"), ...declarations(":root, .wipe", conceptCss), ...blueprint }, "dark", "X-ray");
});

/** Runs the concept's theme.js as a page with this storage would, up to its first paint. */
function themeScript(localStorage) {
  const root = { dataset: {} }, meta = {}, button = { hidden: true }, groups = {};
  const group = () => ({
    html: "",
    insertAdjacentHTML(_, html) { this.html += html; },
    addEventListener(_, handler) { this.choose = value => handler({ target: { value } }); }
  });
  let parsed;
  const document = {
    documentElement: root,
    querySelector: () => meta,
    addEventListener: (_, handler) => { parsed = handler; },
    getElementById: id => id === "theme-button" ? button : (groups[id] ??= group())
  };
  runInNewContext(read("./public/concept/theme.js"), { document, localStorage });
  return { root, meta, button, groups, parse: () => parsed() };
}
const memory = (items = {}) => ({ items, getItem: key => items[key] ?? null, setItem: (key, value) => { items[key] = value; } });
const radios = group => [...group.html.matchAll(/value="(\w+)"( checked)?> ([^<]+)</g)].map(([, id, checked, label]) => [id, label, Boolean(checked)]);

test("the concept's Theme panel offers the app's themes in menu order, Indigo first", () => {
  const page = themeScript(memory());
  assert.deepEqual({ ...page.root.dataset }, { js: "", appearance: "auto", theme: "indigo" });
  page.parse();
  assert.deepEqual(radios(page.groups["choose-theme"]), appThemes().map(([id, name]) => [onSite(id), name, id === "indigo"]));
  assert.deepEqual(radios(page.groups["choose-appearance"]).map(([id]) => id), ["auto", ...POLARITIES]);
  assert.equal(page.button.hidden, false);
});

test("the concept applies the visitor's last choice before the first paint", () => {
  const storage = memory(), first = themeScript(storage);
  first.parse();
  first.groups["choose-theme"].choose("lichen");
  first.groups["choose-appearance"].choose("light");
  assert.deepEqual({ ...first.root.dataset }, { js: "", appearance: "light", theme: "lichen" });
  const reloaded = themeScript(storage);
  assert.deepEqual({ ...reloaded.root.dataset }, { js: "", appearance: "light", theme: "lichen" });
  assert.equal(reloaded.meta.content, "light");
});

test("the concept keeps working with an unknown saved theme or blocked storage", () => {
  const unknown = themeScript(memory({ "twin-panes:concept-theme": "sepia" }));
  assert.equal(unknown.root.dataset.theme, "indigo");
  const refuse = () => { throw new Error("blocked"); };
  const blocked = themeScript({ getItem: refuse, setItem: refuse });
  blocked.parse();
  blocked.groups["choose-theme"].choose("paper");
  assert.equal(blocked.root.dataset.theme, "paper");
});
