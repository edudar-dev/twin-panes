// Holds the page's themes to the app's: the same ones, in menu order, in the same colors.
// Run with: node --test site/*.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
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

const declarations = selector => {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const block = css.match(new RegExp(`^${escaped} \\{([^}]*)\\}`, "m"));
  assert.ok(block, selector);
  return Object.fromEntries([...block[1].matchAll(/--([\w-]+):\s*([^;]+);/g)].map(([, name, value]) => [name, value.trim()]));
};

/** What a color variable comes to under a theme, following var() and light-dark(). */
function resolve(vars, value, polarity) {
  const call = value.match(/^(var|light-dark)\((.*)\)$/);
  if (!call) return value.replace(/^#(\w)(\w)(\w)$/, "#$1$1$2$2$3$3").toLowerCase();
  if (call[1] === "var") return resolve(vars, vars[call[2].slice(2)], polarity);
  let depth = 0;
  const comma = [...call[2]].findIndex(c => (depth += c === "(" ? 1 : c === ")" ? -1 : 0) === 0 && c === ",");
  const [light, dark] = [call[2].slice(0, comma), call[2].slice(comma + 1)].map(part => part.trim());
  return resolve(vars, polarity === "light" ? light : dark, polarity);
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
