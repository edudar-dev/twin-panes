// Puts the website's screenshots in R2 and writes down their names for the site.
// Run with: node scripts/publish-site-screenshots.mjs [folder]
// docs/DEVELOPMENT.md#website-screenshots

import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";

const BUCKET = "twin-panes-site-shots";
const VIEWS = ["panels", "quick", "hex"];
const APPEARANCES = ["light", "dark"];
const SIZE = "1280x765";
/** Enough of a SHA-256 that two captures never share a name. */
const HASH_LENGTH = 16;

const root = new URL("../", import.meta.url);

/** A WebP's size: from the canvas of an extended file, or the frame of a plain lossy one. */
function sizeOf(bytes) {
  return bytes.toString("latin1", 12, 16) === "VP8X"
    ? `${bytes.readUIntLE(24, 3) + 1}x${bytes.readUIntLE(27, 3) + 1}`
    : `${bytes.readUInt16LE(26) & 0x3fff}x${bytes.readUInt16LE(28) & 0x3fff}`;
}

/**
 * The captures to publish: each with its `name` (view-theme-appearance) and content `hash`,
 * and the `key` it has in the bucket. Throws unless `files`, a map of file name to bytes,
 * holds exactly one capture of each view in each of `themes`, Light and Dark, at one size.
 */
export function planShots(files, themes) {
  const names = VIEWS.flatMap(view => themes.flatMap(theme => APPEARANCES.map(mode => `${view}-${theme}-${mode}`)));
  const extra = [...files.keys()].find(file => !file.startsWith(".") && !names.includes(file.replace(/\.webp$/, "")));
  if (extra) throw new Error(`${extra} is not a capture of a view in a theme`);
  return names.map(name => {
    const bytes = files.get(`${name}.webp`);
    if (!bytes) throw new Error(`${name}.webp is missing`);
    if (sizeOf(bytes) !== SIZE) throw new Error(`${name}.webp is ${sizeOf(bytes)}, not ${SIZE}`);
    const hash = createHash("sha256").update(bytes).digest("hex").slice(0, HASH_LENGTH);
    return { name, hash, key: `shots/${name}.${hash}.webp` };
  });
}

/** The module that tells the site each capture's hash. */
export function namesModule(shots) {
  const lines = [...shots].sort((a, b) => a.name.localeCompare(b.name)).map(({ name, hash }) => `  "${name}": "${hash}"`);
  return `// Written by scripts/publish-site-screenshots.mjs: each screenshot's content hash, which is
// part of its name in R2.
export const SHOT_HASHES = {
${lines.join(",\n")}
};
`;
}

/** The page's ids of the app's themes, which are its names but for High Contrast. */
function appThemes() {
  const source = readFileSync(new URL("TwinPanesKit/Sources/TwinPanesCore/AppTheme.swift", root), "utf8");
  const start = source.indexOf("enum AppTheme");
  const body = source.slice(start, source.indexOf("var displayName", start));
  return [...body.matchAll(/^ +case (\w+)$/gm)].map(([, id]) => (id === "highContrast" ? "contrast" : id));
}

function publish(folder) {
  const files = new Map(readdirSync(folder).map(name => [name, readFileSync(new URL(name, folder))]));
  const shots = planShots(files, appThemes());
  for (const { name, key } of shots) {
    execFileSync("npx", ["wrangler", "r2", "object", "put", `${BUCKET}/${key}`,
      "--file", fileURLToPath(new URL(`${name}.webp`, folder)), "--content-type", "image/webp", "--remote"],
    { stdio: ["ignore", "ignore", "inherit"] });
  }
  // Written last, so that the site never names a capture that isn't there.
  writeFileSync(new URL("site/public/shot-names.js", root), namesModule(shots));
  console.log(`${shots.length} captures in R2, named in site/public/shot-names.js`);
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const folder = process.argv[2];
  publish(folder ? pathToFileURL(`${folder}/`) : new URL("build/site-shots/", root));
}
