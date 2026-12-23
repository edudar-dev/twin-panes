// The landing page's own copy, mark and pickers, laid out by the shared edition.

import { edition } from "./edition.js";
import { esc, PRETTY, inspector, recording, markdownView, layoutPicker, TRAIL } from "./public/formats.js";

const REPO = "https://github.com/edudar-dev/twin-panes";

// The family's rail tile, with the rail as the divider between two panels.
const bars = (x, fill, widths, on) => widths.map((w, i) => `<rect x="${x}" y="${12 + i * 11}" width="${w}" height="7" fill="${i === on ? "#FF7A45" : fill}"/>`).join("");
const ICON = `<svg class="icon" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" aria-hidden="true"><rect width="64" height="64" rx="10" fill="#1B2358"/><rect x="29" width="6" height="64" fill="#3A4690"/><rect x="29" y="23" width="6" height="18" fill="#8FA2FF"/>${bars(8, "#E4E8FF", [13, 17, 10, 15], 1)}${bars(39, "#6F80DA", [17, 11, 15, 9], -1)}</svg>`;
const MONO = `<svg class="mark" viewBox="0 0 64 64" fill="currentColor" aria-hidden="true"><path d="M29 2h6v60h-6zM4 9h16v8H4zM4 22h20v8H4zM4 35h12v8H4zM4 48h18v8H4zM40 9h20v8H40zM40 22h13v8H40zM40 35h18v8H40zM40 48h11v8H40z"/></svg>`;
// The app's own icon, from TwinPanes/AppIcon.icon.
const L = (x, list, c) => `<g stroke="${c}" stroke-width="16" stroke-linecap="round">${list.map(([y, x2]) => `<path d="M${x} ${y}H${x2}"/>`).join("")}</g>`;
const APP_ICON = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="88 88 848 848" aria-hidden="true"><defs><linearGradient id="g" x2="0" y2="1"><stop stop-color="#3F55C8"/><stop offset="1" stop-color="#2B3FA6"/></linearGradient></defs><rect x="100" y="100" width="824" height="824" rx="186" fill="url(#g)"/><g fill="#0B1242" stroke-width="10"><rect x="196" y="226" width="300" height="512" rx="34" stroke="#FF8A57"/><rect x="528" y="226" width="300" height="512" rx="34" stroke="#33449A"/></g>${L(240, [[300, 430], [362, 390], [486, 410], [548, 360], [610, 420], [672, 380]], "#9FB0FF")}${L(572, [[300, 760], [362, 700], [424, 740], [486, 680], [548, 750], [610, 710], [672, 730]], "#4F62B8")}<rect x="216" y="396" width="260" height="58" rx="16" fill="#FF7A45"/><path d="M240 425H400" stroke="#0B1242" stroke-width="16" stroke-linecap="round"/><rect x="196" y="780" width="88" height="40" rx="12" fill="#FF7A45"/><g fill="#5468cf">${[304, 412, 520, 628, 736].map(x => `<rect x="${x}" y="780" width="88" height="40" rx="12"/>`).join("")}</g></svg>`;

const stroke = `viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round" aria-hidden="true"`;
const GITHUB = `<path d="M12 0a12 12 0 0 0-3.8 23.4c.6.1.8-.3.8-.6v-2.3c-3.34.72-4.04-1.42-4.04-1.42-.55-1.39-1.34-1.76-1.34-1.76-1.09-.74.08-.73.08-.73 1.21.08 1.84 1.24 1.84 1.24 1.07 1.83 2.81 1.3 3.5.99.1-.78.41-1.31.76-1.61-2.67-.3-5.47-1.33-5.47-5.93 0-1.31.47-2.38 1.24-3.22-.12-.3-.54-1.52.12-3.18 0 0 1.01-.32 3.3 1.23a11.5 11.5 0 0 1 6.01 0c2.29-1.55 3.3-1.23 3.3-1.23.66 1.66.24 2.88.12 3.18a4.63 4.63 0 0 1 1.24 3.22c0 4.61-2.81 5.62-5.48 5.92.43.37.81 1.1.81 2.22v3.38c0 .32.22.71.83.59A12 12 0 0 0 12 0Z"/>`;
const links = `
<a href="${REPO}#readme" aria-label="Docs" title="Docs"><svg class="mobile-icon" ${stroke}><path d="M12 6C9 4 5 4 2 5v14c3-1 7-1 10 1 3-2 7-2 10-1V5c-3-1-7-1-10 1v14"/></svg><span>Docs</span></a>
<a href="${REPO}/milestones" aria-label="Roadmap" title="Roadmap"><svg class="mobile-icon" ${stroke}><path d="M5 22V3h14l-3 5 3 5H5"/></svg><span>Roadmap</span></a>
<a href="${REPO}" aria-label="GitHub" title="GitHub"><svg width="19" height="19" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">${GITHUB}</svg><span>GitHub</span></a>`;
const soon = `<span class="soon">coming soon</span>`;

const banner = `<div class="spread">
<div class="plate"><img src="/hero.webp" width="3640" height="1024" alt="Pixel art: an orange cat walks a mountain path at dusk while a dark cat watches the sunset from a rock"></div>
<div class="lede">
<h2 class="headline">Eight paws.<br><em>Built for the keyboard.</em></h2>
<p>A fast file manager for macOS that also reads, colors and edits what’s inside your files.</p>
<div class="actions"><a class="cta" href="#try">Try it on this page</a><a class="quiet" href="#install">Build it from source</a></div>
</div>
</div>`;

const THEMES = [["system", "System"], ["nord", "Nord"], ["solarized", "Solarized"], ["gruvbox", "Gruvbox"], ["contrast", "High Contrast"]];
const panel = i => `<div class="panel" data-i="${i}"><div class="tabs"></div><div class="view"></div><div class="status"></div></div>`;
const PANEL = d => `<svg viewBox="0 0 18 14" width="18" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><rect x="1" y="1" width="16" height="12" rx="2.5"/><path d="${d}"/></svg>`;
const tryIt = `<section id="try">
<div class="lead"><div><h2>Try it here</h2>
<p class="desk">This window works. Click it, then use the arrow keys, <kbd>Tab</kbd>, <kbd>Return</kbd> and the function keys, or pick something to try.</p><p class="touch">This window works. Tap a file to select it, double-tap to open it, or pick something to try.</p></div>
<div class="choices" role="radiogroup" aria-label="Theme"><span>Theme</span>
${THEMES.map(([id, label], i) => `<input type="radio" name="theme" value="${id}" id="theme-${id}"${i ? "" : " checked"}><label for="theme-${id}">${label}</label>`).join("\n")}
</div></div>
<div class="tries">
<button type="button" data-try="view"><kbd>F3</kbd>View a JSON file</button>
<button type="button" data-try="copy"><kbd>F5</kbd>Copy to the other panel</button>
<button type="button" data-try="markdown"><kbd>F4</kbd>Edit Markdown side by side</button>
<button type="button" data-try="hex"><kbd>⌘F</kbd>Search a recording’s bytes</button>
<button type="button" data-try="preview"><kbd>⇧⌘P</kbd>Show the preview pane</button>
</div>
<div id="app" tabindex="0" role="application" aria-label="Interactive mock of Twin Panes" aria-describedby="app-end" class="skin" data-theme="system" data-icon="data:image/svg+xml,${encodeURIComponent(APP_ICON)}">
<div class="title"><span class="lights"><i></i><i></i><i></i></span><button type="button" data-act="sidebar" aria-label="Sidebar">${PANEL("M6 1v12")}</button><button type="button" class="leave-single" data-act="single" hidden>Exit Single Pane Mode</button><span class="right"><button type="button" data-act="activity" aria-label="Activity"><svg viewBox="0 0 16 16" width="17" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><circle cx="8" cy="8" r="7"/><path d="M6 11V5L4.5 6.5M10 5v6l1.5-1.5"/></svg></button><button type="button" data-act="preview" aria-label="Preview pane">${PANEL("M12 1v12")}</button></span></div>
<div class="side"></div>
<div class="panels">${panel(0)}<div class="divider"></div>${panel(1)}</div>
<div class="preview"></div>
<div class="strip" hidden></div>
<div class="keys"></div>
<div class="popover" hidden></div><div class="sheets" hidden></div>
</div>
<span id="app-end" tabindex="-1">A mock of the app with a made-up disk; it can’t see your files.<span class="desk"> <kbd>Esc</kbd> leaves the window. On most Mac keyboards, hold <kbd>fn</kbd> for the function keys.</span></span>
<div class="say" role="status" style="position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)"></div>
</section>`;

const show = (what, label) => `<p class="show"><button type="button" data-try="${what}">${label}</button></p>`;
const ROOM = `{"room":315,"guest":"D. Cooper","orders":[{"time":"07:15","item":"coffee"},{"time":"07:22","item":"bacon","crisp":true}],"tip":4.25}`;
const LEDGER = `room,guest,nights,rate\n101,M. Alder,2,48.00\n204,"Pike, J. and family",5,62.50\n209,S. Fern,1,48.00\n315,D. Cooper,14,40.00`;
const LINEN = `# Second floor\nshift: morning\nrooms: [201, 204, 209]\nlinen:\n  sheets: 24\n  towels: 40\nquiet_hours: true`;
const CABINET = `<cabinet><key room="101" spare="yes"/><key room="204" spare="no"/><key room="315" spare="yes"/></cabinet>`;
const key = (room, spare) => `  &lt;<i class="t">key</i> <i class="w">room</i>=<i class="s">"${room}"</i> <i class="w">spare</i>=<i class="s">"${spare}"</i>/&gt;`;
const FILES = [
  ["json", "JSON", "Room Service.json", ROOM, PRETTY.json(ROOM)],
  ["csv", "CSV", "Guest Ledger 1989.csv", LEDGER, PRETTY.csv(LEDGER)],
  ["yaml", "YAML", "Housekeeping.yaml", LINEN, PRETTY.yaml(LINEN)],
  ["xml", "XML", "Key Cabinet.xml", CABINET, `&lt;<i class="t">cabinet</i>&gt;\n${key(101, "yes")}\n${key(204, "no")}\n${key(315, "yes")}\n&lt;/<i class="t">cabinet</i>&gt;`]
];
const formats = `<section id="formats">
<h2>Structured files, in color</h2>
<p>Quick View (<kbd>F3</kbd>) lays a file out in the other panel and follows your cursor from file to file. Nothing is opened for editing.</p>
<div class="choices" role="group" aria-label="File type">
${FILES.map(([id, label, name, raw, pretty], k) => `<input type="radio" name="shown" id="shown-${id}"${k ? "" : " checked"}><label for="shown-${id}">${label}</label>
<div class="sample skin" data-theme="system"><div class="bar"><strong>${name}</strong><span class="file">as saved</span></div><pre class="raw" tabindex="0">${esc(raw)}</pre><div class="bar"><strong>Pretty</strong><span class="file">in Quick View</span></div><pre class="code" tabindex="0">${pretty}</pre></div>`).join("\n")}
</div>
<p class="small">Also property lists, TOML and .properties. Documents open in Quick Look, and anything else as bytes.</p>
${show("view", "Open one in the window")}
</section>`;
const markdown = `<section id="markdown">
<h2>Markdown, side by side</h2>
<p>Edit the source and watch the page update. The two sides scroll together. This one is live, so type in it.</p>
<div class="sample skin" id="trail" data-theme="system"><div class="bar"><strong>Trail Notes.md</strong>${layoutPicker("Split")}</div>${markdownView(TRAIL, "Split", "trail-text", "Trail Notes.md, Markdown source")}</div>
<p class="small">GitHub-flavored, with tables, task lists and local images. It shares one undo history with Text and Hex.</p>
${show("markdown", "Edit it in the window")}
</section>`;
const tape = recording(), AT = 24;
const byteRows = Array.from({ length: 9 }, (_, r) => {
  const line = [...tape.subarray(r * 8, r * 8 + 8)], on = k => r * 8 + k === AT ? ` class="at"` : "";
  return `<span class="off">${(r * 8).toString(16).toUpperCase().padStart(8, "0")}</span>  ${line.map((v, k) => `<i data-b="${r * 8 + k}"${on(k)}>${v.toString(16).toUpperCase().padStart(2, "0")}</i>`).join(" ")}  ${line.map((v, k) => `<i data-b="${r * 8 + k}"${on(k)}>${v > 31 && v < 127 ? esc(String.fromCharCode(v)) : "."}</i>`).join("")}`;
}).join("\n");
const hex = `<section id="hex">
<h2>Any file, down to the bytes</h2>
<p>Open a recording, a disk image or a text file as hex. Pick a byte to see what it could mean: the one selected starts the sample rate, 44100.</p>
<div class="sample skin" id="wave" data-theme="system"><div class="bar"><strong>Tape 0224 1130.wav</strong><span class="file">Hex</span></div><div class="look-in"><pre class="bytes hex-text" tabindex="0" role="group" aria-label="First bytes of a recording; use the arrow keys to move">${byteRows}</pre>${inspector({ bytes: tape, pos: AT })}</div><div class="status">Offset 0x${AT.toString(16).toUpperCase()} (${AT}) · Read-only</div></div>
<ul class="facts">
<li>Multi-gigabyte files open without loading fully; only the part you see is read.</li>
<li>Insert, delete or overwrite. Saving patches only the ranges you changed.</li>
<li>Search hex or text, and get unsaved changes back after a crash.</li>
</ul>
${show("hex", "Search these bytes in the window")}
</section>`;
const half = scheme => `<span class="half" style="color-scheme:${scheme}"><span class="r"><i class="dot"></i>Rooms</span><span class="r on"><i class="dot"></i>Lobby.json</span><code><i class="k">"room"</i>: <i class="n">315</i></code><code><i class="k">"paid"</i>: <i class="w">true</i></code></span>`;
const themes = `<section id="themes">
<h2>Five themes, light and dark</h2>
<p>A theme covers the whole window: file lists, editors, syntax colors and Markdown previews. Pick one and every example on this page follows.</p>
<div class="cards">
${THEMES.map(([id, label], k) => `<button type="button" data-pick="${id}" aria-pressed="${!k}"><strong>${label}</strong><span class="skin duo" data-theme="${id}" aria-hidden="true">${half("light")}${half("dark")}</span></button>`).join("\n")}
</div>
<p class="small">Follow the system or stay light or dark. Settings also has the editor font, size and your own colors.</p>
</section>`;
const KEYS = [["View", "⌘Y", "F3"], ["Edit", "⌃⌘E", "F4"], ["Rename", "⌃⌘R", "F2"], ["Copy to the other panel", "⌃⌘C", "F5"], ["Move to the other panel", "⌃⌘M", "F6"], ["New folder", "⇧⌘N", "F7"], ["Move to Trash", "⌘⌫", "F8"], ["Delete permanently", "⌥⌘⌫", "⇧F8"]];
const keyboard = `<section id="keyboard">
<h2>Keyboard</h2>
<p>The panel you’re in is the source and the other one is the destination, so copying takes one key.</p>
<table><thead><tr><th>Action</th><th>Mac keys</th><th>F-keys</th></tr></thead><tbody>
${KEYS.map(([a, m, f]) => `<tr><td>${a}</td><td><kbd>${m}</kbd></td><td><kbd>${f}</kbd></td></tr>`).join("\n")}
</tbody></table>
<p class="small" style="margin-top:.9rem">Change any of these in Settings. The function-key bar is optional; turn it on from the View menu.</p>
</section>`;

const also = `<section id="also">
<h2>Also built in</h2>
<ul class="facts">
<li><b>Undo for file work.</b> Take back copies, moves and renames, even across volumes.</li>
<li><b>A queue you control.</b> Pause or cancel long copies. If a name is taken, replace, skip, keep both or merge.</li>
<li><b>Details on the side.</b> The preview pane adds permissions, flags and extended attributes to Quick Look.</li>
<li><b>Paths like a shell.</b> Press <kbd>Tab</kbd> to complete a folder name in the path field.</li>
<li><b>Very large folders.</b> Rows appear as they load, and outside changes show up live.</li>
<li><b>Everything where you left it.</b> Windows come back with their panels and tabs.</li>
</ul>
</section>`;
const shots = `<section id="shots">
<h2>The real app</h2>
<div class="pair">
<figure><img src="/quick.jpg" width="1280" height="765" loading="lazy" alt="Twin Panes with a folder on the left and Quick View on the right, showing a one-line JSON file pretty-printed and colored"><figcaption>Quick View on a one-line JSON file.</figcaption></figure>
<figure><img src="/hex.jpg" width="1280" height="765" loading="lazy" alt="Twin Panes showing a WAV file in the hex editor, with a search match highlighted and the data inspector open"><figcaption>A recording in the hex editor, with the data inspector.</figcaption></figure>
</div>
</section>`;
const install = `<section id="install">
<h2>Install</h2>
<div class="methods" role="group" aria-label="Installation method">
<input type="radio" name="method" id="source" checked><label for="source">Source</label>
<div>
<p style="margin-top:.8rem">There’s no download yet, so for now you build it yourself. You need Xcode 16 or later.</p>
<pre><code>git clone ${REPO}
cd twin-panes
scripts/install-local.sh</code></pre>
<p>The script builds a Release copy and puts <b>Twin Panes.app</b> in <code>/Applications</code>. To work on the code instead, see the <a href="${REPO}/blob/main/docs/DEVELOPMENT.md">development guide</a>.</p>
</div>
<input type="radio" name="method" id="dmg"><label for="dmg">Download${soon}</label>
<div><div class="app">${APP_ICON.replaceAll('"g"', '"g2"').replace("url(#g)", "url(#g2)")}<div><h3 style="margin:0">Disk image ${soon}</h3><p>A signed and notarized disk image will come with the first release. There’s nothing to download yet. <a href="${REPO}/issues/42">Follow the release work</a>.</p></div></div></div>
<input type="radio" name="method" id="homebrew"><label for="homebrew">Homebrew${soon}</label>
<div><p style="margin-top:.8rem">A Homebrew cask will follow the first release. The install command will appear here once it works.</p></div>
</div>
</section>`;
const NEXT = ["Drag files between panels and Finder", "Built-in terminal", "Remote connections", "Folder compare and sync", "Batch rename", "Archives"];
const next = `<section id="next">
<h2>What’s next ${soon}</h2>
<ul class="next">${NEXT.map(n => `<li>${n}</li>`).join("")}</ul>
<p>Twin Panes is early and changing quickly. The <a href="${REPO}/milestones">milestones</a> show what’s being worked on.</p>
</section>`;
const platforms = `<section>
<h2>Requirements</h2>
<ul><li>macOS 15 Sequoia or later</li><li>A Mac with Apple silicon</li></ul>
</section>
<section>
<h2>Your files</h2>
<p>Twin Panes is a native AppKit app that runs in the macOS App Sandbox. It asks before it reads a folder for the first time and remembers what you allowed.</p>
</section>`;

export const landingPage = () => edition({
  name: "Twin Panes", hue: 272, icon: ICON, tagline: "a two-panel file manager for macOS",
  description: "A fast, keyboard-first, two-panel file manager for macOS, with structured file viewers, a Markdown editor and a hex editor built in.",
  banner, links, footer: `${MONO}Apache-2.0 license. <a href="${REPO}">edudar-dev/twin-panes</a>`,
  artwork: { gutters: `<svg class="gutter tree-left" aria-hidden="true"></svg><svg class="gutter tree-right" aria-hidden="true"></svg>`, script: ["mock.js", "samples.js", "gutters.js"].map(f => `<script type="module" src="/${f}"></script>`).join("") },
  head: `<link rel="stylesheet" href="/page.css">
<link rel="stylesheet" href="/mock.css">`,
  index: [["try", "Try it"], ["formats", "Formats"], ["markdown", "Markdown"], ["hex", "Hex"], ["themes", "Themes"], ["keyboard", "Keyboard"], ["install", "Install"], ["next", "Next"]],
  rows: [{ content: tryIt }, { content: formats + markdown }, { content: hex + themes }, { content: keyboard + also }, { content: shots }, { content: install + next }, { id: "platforms", content: platforms }]
});
