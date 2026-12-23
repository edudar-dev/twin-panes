import { enc, esc, PRETTY, numbers, inspector, recording, layoutPicker, markdownView, markdownEdited, markdownScrolled, TRAIL, dec } from "./formats.js";
{
// Interactive mock of Twin Panes. Everything lives in memory; no real files are touched.
const root = document.getElementById("app");
const $ = (s, el = root) => el.querySelector(s);

// ---- A made-up disk ----
const at = (d, h, m) => new Date(1989, 1, d, h, m);
const dir = (name, date, ...kids) => ({ name, date, dir: true, kids });
const file = (name, date, body) => ({ name, date, body: typeof body === "string" ? enc.encode(body) : body });
const lines = (n, f) => Array.from({ length: n }, (_, i) => f(i)).join("\n") + "\n";
const two = n => String(n).padStart(2, "0");

/** A real PCM WAV header followed by two seconds of a fading tone. */
let disk = dir("/", at(26, 9, 0), dir("Volumes", at(26, 9, 0), dir("Twin Peaks", at(26, 22, 7),
  dir("Bookhouse", at(26, 12, 20), file("Shelf List.txt", at(26, 12, 20), "Westerns, top shelf\nMaps, second shelf\nReturn what you borrow.\n")),
  dir("Dale Cooper", at(26, 16, 15),
    dir("Tapes to Diane", at(25, 3, 7),
      file("Tape 0224 1130.wav", at(25, 1, 10), recording()),
      file("Transcript 0224.txt", at(25, 2, 9), "Tape 0224, side A.\nStarted at 11:30, stopped at 11:52.\n\nTalked about the road in, the trees and lunch.\nThe pie gets four minutes of its own.\n\nTo do: label side B.\n"),
      file("Transcript 0225.txt", at(25, 3, 7), "Tape 0225, side A.\nMostly rain on the window. Keep it anyway.\n"))),
  dir("Double R Diner", at(26, 13, 19),
    file("Pie Rota.csv", at(26, 13, 19), "day,pie,slices\nMonday,cherry,24\nTuesday,huckleberry,18\nWednesday,cherry,24\nThursday,apple,16\nFriday,cherry,36\n"),
    file("Coffee Order.yaml", at(26, 7, 2), "# Weekly order\nbeans: 12\nroast: dark\ndecaf: false\ndeliver_by: \"06:00\"\n")),
  dir("Ghostwood Forest", at(26, 19, 11), file("Trail Notes.md", at(26, 19, 11), TRAIL)),
  dir("Great Northern Hotel", at(24, 10, 15),
    dir("Ballroom", at(24, 10, 15), file("Seating.csv", at(24, 10, 15), "table,seats\n1,8\n2,8\n3,6\n")),
    dir("Postcards", at(26, 9, 24)),
    dir("Rooms", at(26, 10, 23), file("Room 315.txt", at(26, 10, 23), "Quiet side, view of the falls.\nExtra blanket in the wardrobe.\n")),
    file("Elevator Service Record.txt", at(24, 14, 30), lines(120, i => `1988-${two(i % 12 + 1)}-${two(i % 27 + 1)}  car ${i % 2 + 1}  inspected, cable tension normal`)),
    file("Guest Ledger 1989.csv", at(24, 12, 28), "room,guest,nights,rate\n101,M. Alder,2,48.00\n204,\"Pike, J. and family\",5,62.50\n209,S. Fern,1,48.00\n315,D. Cooper,14,40.00\n402,R. Heron,3,75.00\n"),
    file("Housekeeping.yaml", at(24, 14, 25), "# Second floor\nshift: morning\nrooms: [201, 204, 209]\nlinen:\n  sheets: 24\n  towels: 40\nquiet_hours: true\n"),
    file("Key Cabinet.xml", at(23, 18, 40), "<cabinet><key room=\"101\" spare=\"yes\"/><key room=\"204\" spare=\"no\"/><key room=\"315\" spare=\"yes\"/></cabinet>\n"),
    file("Laundry Tickets.tsv", at(26, 16, 40), "ticket\troom\titems\n" + lines(40, i => `${1200 + i}\t${201 + i % 14}\t${i % 5 + 1}`)),
    file("Lobby Piano Tuning.txt", at(25, 10, 10), "A4 at 440 Hz.\nMiddle octave holds. Top octave runs sharp in the cold.\n"),
    file("Lost and Found.json", at(27, 11, 7), '{"items":[{"what":"umbrella","where":"lobby"},{"what":"one glove","where":"ballroom","claimed":false}]}\n'),
    file("Room Service.json", at(24, 13, 27), '{"room":315,"guest":"D. Cooper","orders":[{"time":"07:15","item":"coffee","milk":false},{"time":"07:20","item":"grapefruit","halves":2},{"time":"07:22","item":"bacon","crisp":true}],"tip":4.25}\n'),
    file("Staff Roster.csv", at(24, 9, 5), "name,desk,shift\n" + lines(18, i => `Clerk ${two(i + 1)},${["front", "bell", "kitchen"][i % 3]},${["day", "evening", "night"][i % 3]}`)),
    file("Wake-up Calls.log", at(23, 13, 25), lines(60, i => `0${5 + i % 4}:${two(i * 7 % 60)} room ${201 + i * 3 % 90} answered`))),
  dir("Packard Sawmill", at(26, 14, 47)),
  dir("Sheriff Station", at(26, 17, 13), file("Evidence Log.tsv", at(26, 17, 13), "tag\titem\tshelf\nA-1\tflashlight\t2\nA-2\tthermos\t2\nA-3\tdoughnut box, empty\t4\n")),
  file("Welcome to Twin Peaks.txt", at(25, 21, 41), "Population: 51,201\n"))));

const isMarkdown = path => ext(nameOf(path)) === "md";
const HOME = ["Volumes", "Twin Peaks"], HOTEL = [...HOME, "Great Northern Hotel"], TAPES = [...HOME, "Dale Cooper", "Tapes to Diane"];
const FAVORITES = [HOME, HOTEL, [...HOME, "Sheriff Station"], [...HOME, "Double R Diner"], [...HOME, "Dale Cooper"], [...HOME, "Ghostwood Forest"]];
const node = path => path.reduce((n, name) => n?.kids?.find(k => k.name === name), disk);
const nameOf = path => path.at(-1) ?? "/";
const clone = n => n.dir ? { ...n, kids: n.kids.map(clone) } : { ...n };
const sizeOf = n => n.dir ? n.kids.reduce((s, k) => s + sizeOf(k), 0) : n.body.length;
const countOf = n => n.dir ? n.kids.reduce((s, k) => s + countOf(k), 1) : 1;
const ext = name => (name.match(/\.([^.]+)$/)?.[1] ?? "").toLowerCase();
const KINDS = { txt: "Text", log: "Text", csv: "Comma-separated values", tsv: "Tab-separated values", yaml: "YAML", xml: "XML text", json: "JSON", wav: "Waveform audio", md: "Markdown" };
const FORMATS = { json: "JSON", xml: "XML", yaml: "YAML", csv: "CSV", tsv: "TSV" };
const kindOf = n => n.dir ? "Folder" : KINDS[ext(n.name)] ?? "Document";
const bytes = n => n < 1000 ? `${n} byte${n === 1 ? "" : "s"}` : n < 1e6 ? `${Math.round(n / 1000)} KB` : `${(n / 1e6).toFixed(1)} MB`;
const when = d => d.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" }) + " at " + d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });

// ---- State ----
let ids = 0;
const browser = (path, cur) => ({ id: ++ids, type: "browser", path, cur, sel: new Set([cur]), sort: "name", up: true });
const S = {
  active: 0, split: 50, single: false, sidebar: true, preview: false, popover: false, sheet: null, ops: [], note: "",
  panels: [
    { at: 0, tabs: [browser(HOTEL, "Room Service.json")] },
    { at: 1, tabs: [browser([...HOME, "Dale Cooper"], ".."), browser(HOME, "..")] }
  ]
};
let undo = [], redo = [];
const tabOf = i => S.panels[i].tabs[S.panels[i].at];
const other = i => 1 - i;
const narrow = () => root.clientWidth < 620;

function listing(tab) {
  const by = { name: n => n.name.toLowerCase(), size: n => n.dir ? -1 : n.body.length, date: n => +n.date, kind: kindOf }[tab.sort];
  const kids = [...(node(tab.path)?.kids ?? [])].sort((a, b) => {
    if (!!a.dir !== !!b.dir) return a.dir ? -1 : 1;
    const x = by(a), y = by(b), c = x < y ? -1 : x > y ? 1 : a.name.localeCompare(b.name);
    return tab.up ? c : -c;
  });
  return tab.path.length ? [{ name: "..", dir: true, parent: true, date: null }, ...kids] : kids;
}
const chosen = tab => listing(tab).filter(n => !n.parent && tab.sel.has(n.name));
/** The browser that a command acts on: the active panel's, or the other one's beside a viewer. */
function source() {
  const mine = tabOf(S.active);
  if (mine.type === "browser") return mine;
  const theirs = tabOf(other(S.active));
  return theirs.type === "browser" ? theirs : null;
}
const sideOf = tab => S.panels.findIndex(p => p.tabs.includes(tab));
/** A tab's own field: both panels can show an editor, so an id alone may find the other one. */
const ownField = (tab, id) => $(`.panel[data-i="${sideOf(tab)}"] #${id}`);

// ---- Icons ----
const FOLDER = `<svg class="ic" viewBox="0 0 16 13" aria-hidden="true"><path fill="#3fa9dc" d="M1 2q0-1 1-1h4l1.500 1.500H14q1 0 1 1V11q0 1-1 1H2q-1 0-1-1z"/><path fill="#6cc8f0" d="M1 4.500h14V11q0 1-1 1H2q-1 0-1-1z"/></svg>`;
const OUTLINE = `<svg class="ic" viewBox="0 0 16 13" fill="none" stroke="currentColor" aria-hidden="true"><path d="M1.5 10.5V2.5q0-1 1-1h3l1.5 1.5h6.5q1 0 1 1v6.5q0 1-1 1h-11q-1 0-1-1zM1.5 5h13"/></svg>`;
const PAGE = `<svg class="ic" viewBox="0 0 16 16" aria-hidden="true"><path fill="#f4f4f6" stroke="#8a8a90" stroke-width=".7" d="M3.500 1h6L13 4.500V15H3.500z"/><path stroke="#8a8a90" d="M5.500 7h5M5.500 9.500h5M5.500 12h3.500" fill="none"/></svg>`;
const EYE = `<svg class="ic" viewBox="0 0 16 16" fill="none" stroke="currentColor" aria-hidden="true"><path d="M1 8q7-9 14 0-7 9-14 0z"/><circle cx="8" cy="8" r="2"/></svg>`;
const PANEL = right => `<svg viewBox="0 0 18 14" width="18" fill="none" stroke="currentColor" stroke-width="1.300" aria-hidden="true"><rect x="1" y="1" width="16" height="12" rx="2.500"/><path d="${right ? "M12 1v12" : "M6 1v12"}"/></svg>`;
const ARROWS = `<svg viewBox="0 0 16 16" width="17" fill="none" stroke="currentColor" stroke-width="1.300" aria-hidden="true"><circle cx="8" cy="8" r="7"/><path d="M6 11V5L4.500 6.500M10 5v6l1.500-1.500"/></svg>`;
const icon = n => n.dir ? FOLDER : PAGE;

// ---- Views ----
const PATH_ICON = FOLDER;
function pathBar(tab, i) {
  return `<div class="path">${["/", ...tab.path].map((p, k) =>
    `<button data-act="go" data-panel="${i}" data-depth="${k}">${PATH_ICON}<span>${esc(p)}</span></button>`).join("<b>›</b>")}</div>`;
}
const rowId = (tab, k) => `mock-row-${tab.id}-${k}`;
function browserView(tab, i) {
  const rows = listing(tab), focus = i === S.active;
  const head = (key, title) => `<button data-act="sort" data-key="${key}" data-panel="${i}">${title}${tab.sort === key ? `<b>${tab.up ? "⌃" : "⌄"}</b>` : ""}</button>`;
  return `${pathBar(tab, i)}
<div class="cols">${head("name", "Name")}${head("size", "Size")}${head("date", "Date Modified")}${head("kind", "Kind")}</div>
<div class="list${focus ? " focus" : ""}" role="listbox" aria-label="${esc(nameOf(tab.path))}" data-keep="${tab.id}">${rows.map((n, k) =>
    `<div class="row-item" id="${rowId(tab, k)}" role="option" aria-selected="${tab.sel.has(n.name)}" data-row="${esc(n.name)}" data-panel="${i}"><span>${icon(n)}<em>${esc(n.name)}</em></span><span>${n.dir ? "--" : bytes(n.body.length)}</span><span>${n.date ? when(n.date) : ""}</span><span>${n.parent ? "" : kindOf(n)}</span></div>`).join("")}</div>`;
}
function modesOf(tab, n) {
  const f = tab.format ?? FORMATS[ext(n.name)];
  return f && f !== "Plain Text" ? ["Pretty", "Text", "Hex"] : ext(n.name) === "wav" ? ["Hex"] : ["Text", "Hex"];
}
const seg = (act, options, on) => `<span class="seg">${options.map(o => `<button data-act="${act}" data-v="${o}" aria-pressed="${o === on}">${o}</button>`).join("")}</span>`;
/** The file a Quick View shows: its own when kept, else the one under the followed cursor. */
function quickNode(tab) {
  if (tab.path) return node(tab.path);
  return listing(tab.follow).find(n => n.name === tab.follow.cur);
}
function quickView(tab) {
  const n = quickNode(tab);
  if (!n || n.dir) return `<div class="bar"><strong>${esc(n && !n.parent ? n.name : "Quick View")}</strong></div><div class="empty">Select a file to view it.</div>`;
  const modes = modesOf(tab, n), mode = modes.includes(tab.mode) ? tab.mode : modes[0];
  tab.shown = mode;
  const format = tab.format ?? FORMATS[ext(n.name)] ?? "Plain Text";
  const picker = modes[0] === "Hex" ? "" : `<select data-act="format" aria-label="Read as">${[...Object.values(FORMATS), "Plain Text"].map(f => `<option${f === format ? " selected" : ""}>${f}</option>`).join("")}</select>`;
  let body;
  if (mode === "Hex") body = `<div class="hex" data-hex="ro"></div>`;
  else {
    const text = dec.decode(n.body);
    let html = esc(text);
    if (mode === "Pretty") try { html = PRETTY[format.toLowerCase()](text); } catch { html = `<i class="c">This file doesn't parse as ${format}. Showing it as text.</i>\n\n${esc(text)}`; }
    body = `<pre class="code${mode === "Text" ? " wrap" : ""}">${html}</pre>`;
  }
  return `<div class="bar"><strong>${esc(n.name)}</strong>${picker}${seg("mode", modes, mode)}<button class="btn" data-act="edit">Edit</button>${tab.path ? "" : `<button class="btn" data-act="keep">Keep</button>`}</div>${body}`;
}
function editorView(tab) {
  const wav = ext(nameOf(tab.path)) === "wav";
  const find = tab.find ? `<div class="bar find"><input id="mock-find" data-act="find" value="${esc(tab.find.q)}" placeholder="Find" aria-label="Find" autocomplete="off" spellcheck="false"><button class="btn" data-act="next">Find Next</button><small>${tab.find.q ? tab.find.hits.length ? `${tab.find.i + 1} of ${tab.find.hits.length}` : "Not found" : ""}</small><button class="btn" data-act="find-done">Done</button></div>` : "";
  const md = isMarkdown(tab.path), layout = tab.layout ?? "Source";
  const head = `<div class="bar">${wav ? seg("editor-mode", ["Hex"], "Hex") : seg("editor-mode", ["Text", "Hex"], tab.mode)}${tab.mode === "Hex" ? seg("ins", ["Insert", "Overwrite"], tab.over ? "Overwrite" : "Insert") : (md && layout === "Preview" ? "" : `<span class="chip">UTF-8</span><span class="chip">LF</span>`) + (md ? layoutPicker(layout) : "")}</div>${find}`;
  if (tab.mode === "Hex") return `${head}<div class="hexwrap"><div class="hex" data-hex="rw"></div>${inspector(tab)}</div>`;
  const text = dec.decode(tab.bytes);
  if (md) return head + markdownView(text, layout, "mock-text", nameOf(tab.path), "e" + tab.id);
  return `${head}<div class="edit" data-keep="e${tab.id}"><div class="nums" aria-hidden="true">${numbers(text)}</div><textarea id="mock-text" wrap="off" spellcheck="false" aria-label="${esc(nameOf(tab.path))}">${esc(text)}</textarea></div>`;
}
function status(tab, i) {
  if (tab.type === "browser") {
    const all = listing(tab).filter(n => !n.parent), sel = chosen(tab), folders = all.filter(n => n.dir).length;
    const left = !sel.length ? "Parent folder" : sel.length > 1 ? `${sel.length} selected · ${bytes(sel.reduce((s, n) => s + sizeOf(n), 0))}` : sel[0].dir ? sel[0].name : `${sel[0].name} · ${bytes(sel[0].body.length)}`;
    return `<span>${esc(left)}</span><span>${all.length} item${all.length === 1 ? "" : "s"} (${folders} folder${folders === 1 ? "" : "s"})</span>`;
  }
  if (tab.type === "quick") {
    const n = quickNode(tab);
    return !n || n.dir ? "" : `<span>${esc(n.name)} · ${bytes(n.body.length)} · ${tab.shown} · Read-only</span>`;
  }
  const size = `Size ${bytes(tab.bytes.length)}${tab.bytes.length > 999 ? ` (${tab.bytes.length.toLocaleString("en-US")} bytes)` : ""}`;
  return tab.mode === "Hex" ? `<span>Offset 0x${tab.pos.toString(16).toUpperCase()} (${tab.pos}) · ${size}</span><span>${tab.dirty ? "Edited" : ""}</span>` : `<span>UTF-8 · LF · ${size}</span><span>${tab.dirty ? "Edited" : ""}</span>`;
}
const titleOf = tab => tab.type === "browser" ? nameOf(tab.path) : tab.type === "quick" ? quickNode(tab)?.name ?? "Quick View" : nameOf(tab.path);
function tabs(i) {
  const p = S.panels[i], browsers = p.tabs.filter(t => t.type === "browser").length;
  return p.tabs.map((t, k) => `<div class="tab" data-on="${k === p.at}"><button data-act="tab" data-panel="${i}" data-k="${k}" aria-label="Show ${esc(titleOf(t))}">${t.type === "browser" ? FOLDER : t.type === "quick" ? EYE : PAGE}<span>${t.dirty ? "● " : ""}${esc(titleOf(t))}</span></button>${t.type !== "browser" || browsers > 1 ? `<button class="x" data-act="close" data-panel="${i}" data-k="${k}" aria-label="Close ${esc(titleOf(t))}">×</button>` : ""}</div>`).join("");
}
function previewPane() {
  const tab = source(), sel = tab ? chosen(tab) : [];
  if (!sel.length) return `<div class="empty">No selection</div>`;
  if (sel.length > 1) return `<div class="meta"><h4>${sel.length} items selected</h4><dl><dt>Total Size</dt><dd>${bytes(sel.reduce((s, n) => s + sizeOf(n), 0))}</dd></dl></div>`;
  const n = sel[0], size = sizeOf(n);
  const look = n.dir ? `<div class="big">${FOLDER}</div>` : ext(n.name) === "wav" ? `<div class="big wave"><svg viewBox="0 0 120 40" aria-hidden="true"><path stroke="currentColor" stroke-width="2" d="${Array.from({ length: 30 }, (_, i) => { const h = 3 + 15 * Math.abs(Math.sin(i * 1.7)) * (1 - i / 34); return `M${i * 4 + 2} ${20 - h}V${20 + h}`; }).join("")}"/></svg></div>` : `<pre class="page">${esc(dec.decode(n.body.slice(0, 700)))}</pre>`;
  const rows = [["Kind", kindOf(n)], ["Size", bytes(size)], ["Modified", when(n.date)], ["Permissions", n.dir ? "drwxr-xr-x (755)" : "-rw-r--r-- (644)"], ["Owner", "cooper : staff"]];
  return `<div class="look">${look}</div><div class="meta"><h4>${esc(n.name)}</h4><dl>${rows.map(([k, v]) => `<dt>${k}</dt><dd>${esc(v)}</dd>`).join("")}</dl></div>`;
}
const amount = o => `${bytes(Math.round(o.total * o.done))} of ${bytes(o.total)}`;
function operations() {
  return S.ops.length ? S.ops.slice(-4).reverse().map(o => `<div class="op"><span>${esc(o.title())}</span>${o.state === "running" || o.state === "paused" ? `<progress data-progress="${o.id}" max="1" value="${o.done}"></progress><small data-amount="${o.id}">${o.state === "paused" ? "Paused" : amount(o)}</small><button class="btn" data-act="pause" data-op="${o.id}">${o.state === "paused" ? "Resume" : "Pause"}</button><button class="btn" data-act="cancel" data-op="${o.id}">Cancel</button>` : ""}</div>`).join("") : `<div class="op"><span>No recent operations</span></div>`;
}
function sheetView() {
  const s = S.sheet;
  if (!s) return "";
  return `<form class="sheet" role="dialog" aria-modal="true" aria-label="${esc(s.message)}"><img alt="" src="${root.dataset.icon}"><p>${esc(s.message)}</p>${s.text === undefined ? "" : `<input id="mock-sheet" aria-label="${esc(s.message)}" value="${esc(s.text)}" autocomplete="off" spellcheck="false">`}${s.refusal ? `<p class="no">${esc(s.refusal)}</p>` : ""}<div>${s.buttons.map((b, i) => `<button type="${i ? "button" : "submit"}" class="btn${i ? "" : " go"}" data-act="answer" data-v="${b}">${b}</button>`).join("")}</div></form>`;
}
const KEYS = [["F2", "Rename…", "rename"], ["F3", "View", "view"], ["F4", "Edit", "edit"], ["F5", "Copy…", "copy"], ["F6", "Move…", "move"], ["F7", "New Folder…", "folder"], ["F8", "Move to Trash", "trash"]];

function set(sel, html) { const el = $(sel); if (el.innerHTML !== html) el.innerHTML = html; }
function render() {
  const kept = {};
  root.querySelectorAll("[data-keep]").forEach(el => kept[el.dataset.keep] = el.scrollTop);
  const field = document.activeElement?.id?.startsWith("mock-") ? document.activeElement : null;
  const caret = field && [field.id, field.selectionStart, field.selectionEnd];
  root.dataset.single = S.single ? S.active : "";
  root.classList.toggle("no-side", !S.sidebar);
  root.classList.toggle("has-preview", S.preview);
  const viewing = [0, 1].find(i => tabOf(i).type !== "browser");
  const split = narrow() && viewing !== undefined && S.split === 50 ? (viewing ? 34 : 66) : S.split;
  $(".panels").style.setProperty("--split", split + "%");
  const path = source()?.path.join("/");
  set(".side", `<p>Favorites</p>${FAVORITES.map((f, i) => `<button data-act="favorite" data-i="${i}"${f.join("/") === path ? ` aria-current="true"` : ""}>${OUTLINE}<span>${esc(nameOf(f))}</span></button>`).join("")}<p>Locations</p><button data-act="location">${OUTLINE}<span>Twin Peaks</span></button>`);
  for (const i of [0, 1]) {
    const tab = tabOf(i), el = $(`.panel[data-i="${i}"]`);
    el.classList.toggle("active", i === S.active);
    set(`.panel[data-i="${i}"] .tabs`, tabs(i));
    set(`.panel[data-i="${i}"] .view`, tab.type === "browser" ? browserView(tab, i) : tab.type === "quick" ? quickView(tab) : editorView(tab));
    const hex = $(".hex", el);
    if (hex) mountHex(hex, tab);
    set(`.panel[data-i="${i}"] .status`, status(tab, i));
  }
  root.querySelectorAll("[data-keep]").forEach(el => { if (kept[el.dataset.keep]) el.scrollTop = kept[el.dataset.keep]; });
  root.querySelectorAll(".list").forEach(reveal);
  const front = tabOf(S.active); // The window keeps focus, so it names the current row.
  if (front.type === "browser") root.setAttribute("aria-activedescendant", rowId(front, listing(front).findIndex(n => n.name === front.cur)));
  else root.removeAttribute("aria-activedescendant");
  set(".preview", S.preview ? previewPane() : "");
  progress();
  const editing = tabOf(S.active).type === "editor";
  set(".keys", editing ? `<button data-act="next"><b>F3</b> Find Next</button>` : KEYS.map(([k, t, a]) => `<button data-act="${a}"><b>${k}</b> ${t}</button>`).join(""));
  set(".sheets", sheetView());
  $(".sheets").hidden = !S.sheet;
  $('[data-act="sidebar"]').setAttribute("aria-pressed", S.sidebar);
  $('[data-act="preview"]').setAttribute("aria-pressed", S.preview);
  $(".leave-single").hidden = !S.single;
  // The sheet's field is outside the panels.
  const again = caret && (ownField(tabOf(S.active), caret[0]) ?? $("#" + caret[0]));
  if (again) { again.focus({ preventScroll: true }); again.setSelectionRange(caret[1], caret[2]); }
}
function progress() {
  const live = S.ops.find(o => o.state === "running" || o.state === "paused");
  $(".strip").hidden = !live;
  if (live) set(".strip", `<span>${esc(live.title())}</span><progress max="1" value="${live.done}"></progress>`);
  $(".popover").hidden = !S.popover;
  if (S.popover) showOperations();
}
/** Redraws the popover only when its buttons change: replacing one mid-press loses the click. */
function showOperations() {
  const box = $(".popover"), shown = S.ops.slice(-4).map(o => o.id + o.state).join();
  if (box.dataset.shown !== shown) { box.dataset.shown = shown; box.innerHTML = operations(); return; }
  for (const o of S.ops.slice(-4)) {
    if (o.state !== "running") continue;
    box.querySelector(`[data-progress="${o.id}"]`).value = o.done;
    box.querySelector(`[data-amount="${o.id}"]`).textContent = amount(o);
  }
}
function reveal(list) {
  const tab = S.panels.flatMap(p => p.tabs).find(t => String(t.id) === list.dataset.keep);
  const row = [...list.children].find(r => r.dataset.row === tab?.cur);
  if (!row) return;
  const top = row.offsetTop - list.offsetTop, h = row.offsetHeight;
  if (top < list.scrollTop) list.scrollTop = top;
  else if (top + h > list.scrollTop + list.clientHeight) list.scrollTop = top + h - list.clientHeight;
}
const say = text => { $(".say", document).textContent = text; };

// ---- Hex: only the visible rows are ever drawn ----
const ROW = 20;
function mountHex(el, tab) {
  const data = () => tab.type === "quick" ? quickNode(tab)?.body ?? new Uint8Array() : tab.bytes;
  const wide = el.clientWidth, cols = wide >= 590 ? 16 : 8;
  tab.cols = cols;
  el.innerHTML = `<div style="height:${Math.ceil((data().length + 1) / cols) * ROW + 12}px"></div><pre></pre>`;
  const key = tab.type === "quick" ? quickNode(tab)?.name : "e";
  if (tab.topKey !== key) { tab.topKey = key; tab.top = 0; }
  const draw = () => {
    tab.top = el.scrollTop;
    const b = data(), first = Math.floor(el.scrollTop / ROW), rows = Math.ceil(el.clientHeight / ROW) + 1, out = [];
    const hit = tab.find?.hits.length ? tab.find.hits[tab.find.i] : -1, span = tab.find ? enc.encode(tab.find.q).length : 0;
    for (let r = first; r < first + rows && r * cols <= b.length; r++) {
      let hex = "", text = "";
      for (let c = 0; c < cols; c++) {
        const i = r * cols + c, here = tab.type === "editor" && i === tab.pos;
        const cls = [here ? tab.over ? "at over" : "at" : "", tab.changed?.has(i) ? "ch" : "", hit >= 0 && i >= hit && i < hit + span ? "hit" : ""].join(" ").trim();
        const v = b[i];
        hex += `<i data-b="${i <= b.length ? i : ""}"${cls ? ` class="${cls}"` : ""}>${v === undefined ? "  " : v.toString(16).toUpperCase().padStart(2, "0")}</i>${c % 8 === 7 ? "  " : " "}`;
        text += v === undefined ? " " : `<i data-b="${i}"${cls ? ` class="${cls}"` : ""}>${v > 31 && v < 127 ? esc(String.fromCharCode(v)) : "."}</i>`;
      }
      out.push(`<span class="off">${(r * cols).toString(16).toUpperCase().padStart(8, "0")}</span>  ${hex}${text}`);
    }
    const pre = el.lastElementChild;
    pre.style.transform = `translateY(${first * ROW}px)`;
    pre.innerHTML = out.join("\n");
  };
  el.scrollTop = tab.top ?? 0;
  el.onscroll = draw;
  draw();
}
function showByte(tab) {
  const el = $(`.panel[data-i="${sideOf(tab)}"] .hex`);
  if (!el || !tab.cols) return;
  const y = Math.floor(tab.pos / tab.cols) * ROW;
  if (y < tab.top) tab.top = y;
  else if (y + ROW * 2 > tab.top + el.clientHeight) tab.top = y + ROW * 2 - el.clientHeight;
}
function splice(tab, i, count, put, note = true) {
  const old = tab.bytes, next = new Uint8Array(old.length - count + put.length);
  next.set(old.subarray(0, i)); next.set(put, i); next.set(old.subarray(i + count), i + put.length);
  if (note) { tab.undo.push({ i, cut: old.slice(i, i + count), put: Uint8Array.from(put), pos: tab.pos }); tab.redo = []; }
  const shift = put.length - count;
  tab.changed = new Set([...tab.changed].filter(k => k < i || k >= i + count).map(k => k >= i + count ? k + shift : k));
  if (note) for (let k = 0; k < Math.min(put.length, 4096); k++) tab.changed.add(i + k);
  tab.bytes = next; tab.dirty = true;
}
function typeHex(tab, digit) {
  const v = parseInt(digit, 16), p = tab.pos;
  if (tab.low) { splice(tab, p, 1, [tab.bytes[p] & 0xf0 | v]); tab.low = false; tab.pos++; }
  else {
    if (tab.over && p < tab.bytes.length) splice(tab, p, 1, [v << 4 | tab.bytes[p] & 15]); else splice(tab, p, 0, [v << 4]);
    tab.low = true;
  }
}
function rewind(tab, from, to) {
  const e = tab[from].pop();
  if (!e) return;
  splice(tab, e.i, e.put.length, e.cut, false);
  tab[to].push({ i: e.i, cut: e.put, put: e.cut, pos: tab.pos });
  tab.pos = Math.min(e.pos, tab.bytes.length); tab.low = false;
  tab.dirty = tab.bytes.length !== tab.file.length || tab.bytes.some((v, i) => v !== tab.file[i]); // Differs from what was saved.
  if (!tab.dirty) tab.changed.clear();
}

// ---- Sheets ----
function ask(options) {
  return new Promise(done => {
    S.sheet = { ...options, done };
    S.popover = false;
    render();
    const field = $("#mock-sheet") ?? $(".sheet .go");
    field.focus({ preventScroll: true });
    if (options.text !== undefined) { const dot = options.stem ? options.text.lastIndexOf(".") : -1; field.setSelectionRange(0, dot > 0 ? dot : options.text.length); }
  });
}
function answer(button) {
  const s = S.sheet;
  if (!s) return;
  const text = $("#mock-sheet")?.value.trim();
  S.sheet = null;
  render(); root.focus({ preventScroll: true });
  s.done({ button, text });
}

// ---- File operations ----
/** A file of its own for a copy, so that saving one leaves the other alone. */
const duplicate = n => n.dir ? { ...n, kids: n.kids.map(duplicate) } : { ...n, body: n.body.slice() };
/** Writes a file's contents in the disk and in every undo step, which undo file operations, not saves. */
function write(file, body) {
  const old = file.body, visit = n => { if (n.dir) n.kids.forEach(visit); else if (n.body === old) { n.body = body; n.date = new Date(); } };
  [disk, ...undo, ...redo].forEach(visit);
}
function remember() { undo.push(clone(disk)); redo = []; if (undo.length > 40) undo.shift(); }
/** Where a file is now, found by its contents, which a rename or move carries along. */
function whereIs(body, n = disk, path = []) {
  if (!n.dir) return n.body === body ? path : null;
  for (const kid of n.kids) { const found = whereIs(body, kid, [...path, kid.name]); if (found) return found; }
  return null;
}
/** Points open files at their new paths. */
function follow() {
  for (const t of S.panels.flatMap(p => p.tabs)) if (t.file) t.path = whereIs(t.file) ?? t.path;
}
/** Saves an editor's contents, or says why it can't. */
function save(tab) {
  if (!whereIs(tab.file)) { say(`“${nameOf(tab.path)}” is no longer on the disk, so it wasn’t saved.`); return false; }
  write(node(tab.path), tab.bytes.slice());
  tab.file = node(tab.path).body; tab.dirty = false; tab.changed.clear(); say(`Saved “${nameOf(tab.path)}”.`);
  return true;
}
/** Drop cursors and viewers whose files are gone. */
function settle() {
  follow();
  for (const p of S.panels) for (const t of p.tabs) if (t.type === "browser") {
    while (!node(t.path)) t.path = t.path.slice(0, -1);
    const names = listing(t).map(n => n.name);
    t.sel = new Set([...t.sel].filter(n => names.includes(n)));
    if (!names.includes(t.cur)) t.cur = names[Math.min(t.last ?? 0, names.length - 1)];
    if (!t.sel.size) t.sel.add(t.cur);
  }
  for (const p of S.panels) {
    const now = p.tabs[p.at];
    p.tabs = p.tabs.filter(t => t.type !== "quick" || !t.path || node(t.path));
    p.at = Math.max(0, p.tabs.includes(now) ? p.tabs.indexOf(now) : p.tabs.length - 1);
  }
}
const names = list => list.length === 1 ? `“${list[0].name}”` : `${list.length} items`;
const pathText = path => "/" + path.join("/");
async function transfer(move) {
  const tab = source();
  const picked = tab ? chosen(tab) : [];
  if (!picked.length) return say("Select a file first.");
  const from = tab.path, across = S.panels[other(sideOf(tab))].tabs, target = tabOf(other(sideOf(tab)));
  let text = pathText((target.type === "browser" ? target : across.find(t => t.type === "browser") ?? tab).path), refusal, to;
  const verb = move ? "Move" : "Copy";
  for (;;) {
    const a = await ask({ message: `${verb} ${names(picked)} to:`, text, refusal, buttons: [verb, "Cancel"] });
    if (a.button !== verb) return;
    text = a.text; to = text.split("/").filter(Boolean);
    const folder = node(to);
    if (!folder?.dir) refusal = "There is no folder at that path.";
    else if (picked.some(n => n.dir && pathText(to).startsWith(pathText([...from, n.name])))) refusal = "A folder can't go inside itself.";
    else if (move && pathText(to) === pathText(from)) refusal = "The items are already in this folder.";
    else break;
  }
  const jobs = [];
  for (const n of picked) {
    const clash = node([...to, n.name]);
    let how = "Copy";
    if (clash) {
      const both = clash.dir && n.dir;
      const a = await ask({ message: `“${n.name}” already exists in “${nameOf(to)}”.`, buttons: [...(both ? ["Merge"] : []), "Replace", "Keep Both", "Skip", "Stop"] });
      if (a.button === "Stop") return;
      if (a.button === "Skip") continue;
      how = a.button;
    }
    jobs.push({ n: move ? clone(n) : duplicate(n), how });
  }
  if (!jobs.length) return;
  run({
    title: did => `${did ? move ? "Moved" : "Copied" : move ? "Moving" : "Copying"} ${names(picked)} to “${nameOf(to)}”`,
    total: jobs.reduce((s, j) => s + sizeOf(j.n), 0),
    apply() {
      const folder = node(to), home = node(from);
      if (!folder) return;
      const landed = [];
      for (const { n, how } of jobs) {
        let name = n.name;
        const clash = folder.kids.find(k => k.name === name);
        if (how === "Merge" && clash) for (const k of n.kids) { clash.kids = clash.kids.filter(x => x.name !== k.name); clash.kids.push(k); }
        else {
          if (clash && how === "Replace") folder.kids = folder.kids.filter(k => k !== clash);
          for (let i = 2; clash && how !== "Replace" && folder.kids.some(k => k.name === name); i++) name = n.name.replace(/(\.[^.]*)?$/, ` ${i}$1`);
          folder.kids.push({ ...n, name });
        }
        landed.push(name);
      }
      if (move) home.kids = home.kids.filter(k => !jobs.some(j => j.n.name === k.name));
      const there = S.panels.flatMap(p => p.tabs).find(t => t !== tab && t.type === "browser" && pathText(t.path) === pathText(to));
      if (there) { there.sel = new Set(landed); there.cur = landed[0]; }
    }
  });
}
function run({ title, total, apply }) {
  const op = { id: ++ids, done: 0, total, state: "running", title() { return this.state === "cancelled" ? "Stopped " + title(false).replace(/^./, c => c.toLowerCase()) : title(this.state === "done"); } };
  S.ops.push(op);
  render();
  const steps = 26, timer = setInterval(() => {
    if (op.state === "cancelled") { clearInterval(timer); return progress(); }
    if (op.state === "paused") return;
    op.done = Math.min(1, op.done + 1 / steps);
    if (op.done < 1) return progress();
    clearInterval(timer);
    op.state = "done";
    remember(); apply(); settle();
    say(op.title() + ".");
    render();
  }, 55);
}
function quick(title, apply) {
  S.ops.push({ id: ++ids, done: 1, total: 0, state: "done", title: () => title });
  remember(); apply(); settle(); say(title + "."); render();
}
const badName = (name, folder) => !name || /[/:]/.test(name) ? "Use a name without “/” or “:”." : folder.kids.some(k => k.name === name) ? `“${name}” already exists.` : "";

function openInEditor(path) {
  for (const [i, p] of S.panels.entries()) {
    const k = p.tabs.findIndex(t => t.type === "editor" && t.path.join("/") === path.join("/"));
    if (k >= 0) { p.at = k; S.active = i; return p.tabs[k]; }
  }
  const n = node(path), tab = { id: ++ids, type: "editor", path, file: n.body, bytes: n.body.slice(), mode: ext(n.name) === "wav" ? "Hex" : "Text", pos: 0, undo: [], redo: [], changed: new Set(), over: false };
  return tab;
}
function show(tab, i) {
  const p = S.panels[i];
  if (!p.tabs.includes(tab)) p.tabs.push(tab);
  p.at = p.tabs.indexOf(tab);
}
function close(i, k) {
  const p = S.panels[i], now = p.tabs[p.at], gone = p.tabs[k];
  p.tabs.splice(k, 1);
  if (!p.tabs.length) p.tabs.push(browser(tabOf(other(i)).path ?? HOME, ".."));
  p.at = p.tabs.includes(now) ? p.tabs.indexOf(now) : Math.min(k, p.tabs.length - 1);
  if (gone === now) S.active = tabOf(i).type === "browser" && gone.type !== "browser" ? other(i) : i;
  if (tabOf(S.active).type !== "browser" && tabOf(other(S.active)).type === "browser" && gone.type !== "browser") S.active = other(S.active);
  if (S.single && gone.type !== "browser") S.single = false;
}
function findIn(tab, step) {
  const f = tab.find;
  if (!f?.q) return;
  const q = enc.encode(f.q), b = tab.bytes;
  f.hits = [];
  for (let i = 0; i + q.length <= b.length && f.hits.length < 999; i++) { let k = 0; while (k < q.length && b[i + k] === q[k]) k++; if (k === q.length) f.hits.push(i); }
  if (!f.hits.length) return;
  f.i = (f.i + step + f.hits.length) % f.hits.length;
  tab.pos = f.hits[f.i];
  showByte(tab);
}
function selectHit(tab) {
  const f = tab.find, area = ownField(tab, "mock-text");
  if (tab.mode !== "Text" || !f?.hits.length || !area) return;
  const start = dec.decode(tab.bytes.slice(0, f.hits[f.i])).length;
  area.focus({ preventScroll: true }); area.setSelectionRange(start, start + f.q.length);
  area.closest(".edit, .source").scrollTop = Math.max(0, area.value.slice(0, start).split("\n").length * 20 - 80);
}

// ---- Commands ----
const DO = {
  sidebar() { S.sidebar = !S.sidebar; },
  preview() { S.preview = !S.preview; },
  activity() { S.popover = !S.popover; },
  single() { S.single = !S.single; },
  copy: () => transfer(false),
  move: () => transfer(true),
  switch() { S.active = other(S.active); },
  view() {
    const tab = source();
    if (!tab) return;
    const i = other(sideOf(tab)), p = S.panels[i], k = p.tabs.findIndex(t => t.type === "quick" && t.follow === tab && !t.path);
    if (k >= 0 && p.at === k) { close(i, k); S.active = other(i); }
    else if (k >= 0) p.at = k;
    else show({ id: ++ids, type: "quick", follow: tab }, i);
    S.single = false;
  },
  edit() {
    const front = [S.active, other(S.active)].map(tabOf).find(t => t.type === "quick");
    if (front) {
      const n = quickNode(front), i = sideOf(front);
      if (!n || n.dir) return;
      const tab = openInEditor(front.path ?? [...front.follow.path, n.name]), p = S.panels[i];
      if (front.shown === "Hex" && !tab.undo.length) tab.mode = "Hex";
      close(i, p.tabs.indexOf(front)); // Keeps the panel on a tab that still exists.
      show(tab, sideOf(tab) >= 0 ? sideOf(tab) : i);
      S.active = sideOf(tab);
    } else {
      const from = source(), n = from && chosen(from)[0];
      if (!n || n.dir) return say("Select a file to edit.");
      const tab = openInEditor([...from.path, n.name]);
      show(tab, sideOf(tab) >= 0 ? sideOf(tab) : other(sideOf(from)));
      S.active = sideOf(tab);
    }
    if (narrow()) S.single = true;
  },
  async rename() {
    const tab = source(), n = tab && chosen(tab)[0];
    if (!n) return say("Select a file first.");
    let text = n.name, refusal;
    for (;;) {
      const a = await ask({ message: `Rename “${n.name}” to:`, text, stem: !n.dir, refusal, buttons: ["Rename", "Cancel"] });
      if (a.button !== "Rename" || a.text === n.name) return;
      text = a.text; refusal = badName(text, node(tab.path));
      if (!refusal) break;
    }
    quick(`Renamed “${n.name}” to “${text}”`, () => { node([...tab.path, n.name]).name = text; tab.cur = text; tab.sel = new Set([text]); });
  },
  async folder() {
    const tab = source();
    if (!tab) return;
    let text = "untitled folder", refusal;
    for (;;) {
      const a = await ask({ message: `New folder in “${nameOf(tab.path)}”:`, text, refusal, buttons: ["Create", "Cancel"] });
      if (a.button !== "Create") return;
      text = a.text; refusal = badName(text, node(tab.path));
      if (!refusal) break;
    }
    quick(`Made folder “${text}”`, () => { node(tab.path).kids.push(dir(text, new Date())); tab.cur = text; tab.sel = new Set([text]); });
  },
  trash() {
    const tab = source(), picked = tab ? chosen(tab) : [];
    if (!picked.length) return say("Select a file first.");
    tab.last = listing(tab).findIndex(n => n.name === tab.cur);
    quick(`Moved ${names(picked)} to the Trash`, () => { const f = node(tab.path); f.kids = f.kids.filter(k => !picked.some(p => p.name === k.name)); });
  },
  undo() { if (!undo.length) return say("Nothing to undo."); redo.push(clone(disk)); disk = undo.pop(); settle(); say("Undid the last file operation."); },
  redo() { if (!redo.length) return; undo.push(clone(disk)); disk = redo.pop(); settle(); },
  save() {
    const tab = tabOf(S.active);
    if (tab.type === "editor" && tab.dirty) save(tab);
  },
  next() {
    const tab = tabOf(S.active);
    if (tab.type !== "editor") return;
    if (!tab.find?.q) { tab.find ??= { q: "", hits: [], i: -1 }; render(); ownField(tab, "mock-find").focus({ preventScroll: true }); return; }
    findIn(tab, 1); render(); selectHit(tab);
  },
  "find-done"() { tabOf(S.active).find = null; },
  keep() { const t = [0, 1].map(tabOf).find(t => t.type === "quick" && !t.path), n = quickNode(t); t.path = [...t.follow.path, n.name]; t.file = n.body; },
  go(d) { const t = tabOf(+d.panel), from = t.path; S.active = +d.panel; visit(t, from.slice(0, +d.depth), from[+d.depth]); },
  favorite(d) { const t = source(); if (t) visit(t, FAVORITES[+d.i]); },
  location() { const t = source(); if (t) visit(t, HOME); },
  sort(d) { const t = tabOf(+d.panel); S.active = +d.panel; t.up = t.sort === d.key ? !t.up : true; t.sort = d.key; },
  tab(d) { S.panels[+d.panel].at = +d.k; S.active = tabOf(+d.panel).type === "quick" ? other(+d.panel) : +d.panel; },
  async close(d) {
    const t = S.panels[+d.panel].tabs[+d.k];
    if (t.dirty) {
      const a = await ask({ message: `Do you want to save the changes made to “${titleOf(t)}”?`, buttons: ["Save", "Don’t Save", "Cancel"] });
      if (a.button === "Cancel" || !a.button) return;
      if (a.button === "Save" && !save(t)) return;
    }
    close(+d.panel, +d.k); render();
  },
  mode(d) { [0, 1].map(tabOf).filter(t => t.type === "quick").forEach(t => { t.mode = d.v; }); },
  "editor-mode"(d) { const t = tabOf(S.active); t.mode = d.v; t.low = false; },
  layout(d) { const t = tabOf(S.active); t.layout = d.v; if (d.v !== "Source") t.last = d.v; },
  ins(d) { tabOf(S.active).over = d.v === "Overwrite"; tabOf(S.active).low = false; },
  pause(d) { const o = S.ops.find(o => o.id === +d.op); o.state = o.state === "paused" ? "running" : "paused"; },
  cancel(d) { S.ops.find(o => o.id === +d.op).state = "cancelled"; },
  answer(d) { answer(d.v); }
};
function visit(tab, path, cur) {
  if (!node(path)?.dir) return;
  tab.path = path;
  const rows = listing(tab);
  tab.cur = cur && rows.some(n => n.name === cur) ? cur : rows[0]?.name;
  tab.sel = new Set([tab.cur]);
}
function open(tab) {
  const n = listing(tab).find(n => n.name === tab.cur);
  if (!n) return;
  if (n.parent) visit(tab, tab.path.slice(0, -1), nameOf(tab.path));
  else if (n.dir) visit(tab, [...tab.path, n.name]);
  else {
    const e = openInEditor([...tab.path, n.name]);
    show(e, sideOf(e) >= 0 ? sideOf(e) : other(sideOf(tab)));
    S.active = sideOf(e);
    if (narrow()) S.single = true;
  }
}
function act(name, data = {}) { DO[name](data); render(); }

// ---- Input ----
let lastClick = { row: "", time: 0 };
root.addEventListener("click", e => {
  const hit = e.target.closest("[data-act], [data-row], [data-b]");
  const panel = e.target.closest(".panel");
  if (S.sheet && !e.target.closest(".sheet")) return;
  if (S.popover && !e.target.closest(".popover, [data-act=activity]")) { S.popover = false; }
  if (panel && !hit?.dataset.act && tabOf(+panel.dataset.i).type !== "quick") S.active = +panel.dataset.i;
  if (hit?.dataset.row !== undefined) {
    const tab = tabOf(+hit.dataset.panel), name = hit.dataset.row, now = Date.now();
    const twice = lastClick.row === tab.id + name && now - lastClick.time < 450;
    lastClick = { row: tab.id + name, time: now };
    if (e.metaKey || e.ctrlKey) { tab.sel.has(name) && tab.sel.size > 1 ? tab.sel.delete(name) : tab.sel.add(name); tab.sel.delete(".."); tab.cur = name; }
    else { tab.cur = name; tab.sel = new Set([name]); }
    if (twice) { lastClick.time = 0; open(tab); }
  } else if (hit?.dataset.b) {
    const tab = tabOf(S.active);
    if (tab.type === "editor") { tab.pos = +hit.dataset.b; tab.low = false; }
  } else if (hit && hit.tagName !== "SELECT" && hit.tagName !== "INPUT") {
    e.preventDefault();
    if (panel && !["go", "sort", "tab", "close", "mode", "keep", "edit"].includes(hit.dataset.act)) S.active = +panel.dataset.i;
    act(hit.dataset.act, hit.dataset);
    if (!root.contains(document.activeElement)) root.focus({ preventScroll: true });
    return;
  }
  if (e.target.matches("input, textarea, select")) { if (panel) panel.classList.add("active"); return; }
  render();
  root.focus({ preventScroll: true });
});
root.addEventListener("submit", e => { e.preventDefault(); answer(S.sheet.buttons[0]); });
root.addEventListener("change", e => {
  if (e.target.dataset.act !== "format") return;
  const tab = [0, 1].map(tabOf).find(t => t.type === "quick");
  tab.format = e.target.value; tab.mode = undefined; render(); root.focus({ preventScroll: true });
});
root.addEventListener("focusin", e => {
  const panel = e.target.closest(".panel");
  if (["mock-text", "mock-find"].includes(e.target.id) && S.active !== +panel.dataset.i) { S.active = +panel.dataset.i; render(); }
});
root.addEventListener("input", e => {
  const tab = tabOf(S.active);
  if (e.target.id === "mock-text") {
    const next = enc.encode(e.target.value), fresh = !tab.dirty;
    splice(tab, 0, tab.bytes.length, next); tab.changed.clear();
    if (e.target.closest(".md")) markdownEdited(e.target); else e.target.previousElementSibling.textContent = numbers(e.target.value);
    if (fresh) render(); else set(`.panel[data-i="${S.active}"] .status`, status(tab, S.active));
  } else if (e.target.id === "mock-find") { tab.find = { q: e.target.value, hits: [], i: 0 }; findIn(tab, 0); render(); }
});
const FKEYS = { F2: "rename", F3: "view", F4: "edit", F5: "copy", F6: "move", F7: "folder", F8: "trash" };
const CHORDS = { r: "rename", v: "view", e: "edit", c: "copy", m: "move" };
let typed = "", typedAt = 0;
root.addEventListener("keydown", e => {
  if (S.sheet) {
    if (e.key === "Escape") { e.preventDefault(); answer(S.sheet.buttons.at(-1)); } // Cancel, or Stop
    if (e.key === "Tab") { // Keep focus on the sheet, as a modal does.
      const all = [...$(".sheet").querySelectorAll("input, button")], k = all.indexOf(document.activeElement);
      e.preventDefault(); all[(k + (e.shiftKey ? all.length - 1 : 1)) % all.length].focus();
    }
    return;
  }
  const tab = tabOf(S.active), mac = e.metaKey, inField = e.target.matches("textarea, input, select");
  const go = name => { e.preventDefault(); act(name); if (!S.sheet && !inField && name !== "next") root.focus({ preventScroll: true }); };
  if (tab.type === "editor" && (e.key === "F3" || mac && e.key === "g")) return go("next");
  if (tab.type === "editor" && mac && e.key === "f" && !e.ctrlKey) { e.preventDefault(); tab.find ??= { q: "", hits: [], i: -1 }; render(); ownField(tab, "mock-find").focus({ preventScroll: true }); return; }
  if ((mac || e.ctrlKey) && e.key === "s" && tab.type === "editor") return go("save");
  if (e.ctrlKey && mac && "th".includes(e.key) && tab.type === "editor" && ext(nameOf(tab.path)) !== "wav") { e.preventDefault(); return act("editor-mode", { v: e.key === "t" ? "Text" : "Hex" }); }
  if (e.key === "F8" && e.shiftKey) return;
  if (FKEYS[e.key]) return go(FKEYS[e.key]);
  if (mac && e.ctrlKey && e.key === "s") return go("sidebar");
  if (mac && e.ctrlKey && CHORDS[e.key]) return go(CHORDS[e.key]);
  if (mac && e.shiftKey && e.key.toLowerCase() === "p") {
    if (tab.type !== "editor" || !isMarkdown(tab.path) || tab.mode !== "Text") return go("preview");
    e.preventDefault(); return act("layout", { v: (tab.layout ?? "Source") === "Source" ? tab.last ?? "Split" : "Source" });
  }
  if (mac && e.shiftKey && e.key === "Enter") return go("single");
  if (e.key === "Escape") {
    e.preventDefault();
    if (S.popover) return act("activity");
    if (e.target.id === "mock-find") { act("find-done"); return root.focus({ preventScroll: true }); }
    if (S.single) return act("single");
    if (inField) return root.focus({ preventScroll: true });
    return document.getElementById("app-end").focus({ preventScroll: true });
  }
  if (e.target.id === "mock-find" && e.key === "Enter") { e.preventDefault(); findIn(tab, 1); return render(); }
  // The page replaces the text area as it redraws, which drops the browser's own undo.
  if (e.target.id === "mock-text" && (mac || e.ctrlKey) && e.key.toLowerCase() === "z") { e.preventDefault(); return travel(tab, e.shiftKey); }
  if (inField || e.target !== root) return;
  if (tab.type === "editor") return hexKeys(e, tab);
  if (tab.type !== "browser") return;
  if ((mac || e.ctrlKey) && e.key.toLowerCase() === "z") return go(e.shiftKey ? "redo" : "undo");
  if (mac && e.key === "y") return go("view");
  if (mac && e.key === "Backspace" && !e.altKey) return go("trash"); // ⌥⌘⌫ deletes, which the mock leaves out.
  if (e.key === "Tab") return go("switch");
  const rows = listing(tab).map(n => n.name), k = rows.indexOf(tab.cur);
  const to = { ArrowDown: k + 1, ArrowUp: k - 1, PageDown: k + 10, PageUp: k - 10, Home: 0, End: rows.length - 1, ...(mac ? { ArrowLeft: 0, ArrowRight: rows.length - 1 } : {}) }[e.key];
  if (mac && e.key === "ArrowUp") { e.preventDefault(); if (tab.path.length) visit(tab, tab.path.slice(0, -1), nameOf(tab.path)); return render(); }
  if (to !== undefined) {
    e.preventDefault();
    tab.cur = rows[Math.max(0, Math.min(rows.length - 1, to))];
    if (e.shiftKey) { tab.sel.add(tab.cur); tab.sel.delete(".."); } else tab.sel = new Set([tab.cur]);
    return render();
  }
  if (e.key === "Enter") { e.preventDefault(); open(tab); return render(); }
  if (e.key.length === 1 && !mac && !e.ctrlKey && !e.altKey) { // Type to select.
    e.preventDefault();
    typed = Date.now() - typedAt < 800 ? typed + e.key : e.key; typedAt = Date.now();
    const found = rows.find(n => n.toLowerCase().startsWith(typed.toLowerCase()));
    if (found) { tab.cur = found; tab.sel = new Set([found]); render(); }
  }
});
function travel(tab, forward) {
  rewind(tab, ...(forward ? ["redo", "undo"] : ["undo", "redo"]));
  showByte(tab); render();
  // An unchanged panel is not redrawn, though its text area may have been typed in since.
  const area = ownField(tab, "mock-text"), text = dec.decode(tab.bytes);
  if (tab.mode === "Text" && area && area.value !== text) area.value = text;
}
function hexKeys(e, tab) {
  if (tab.mode !== "Hex") return;
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "z") { e.preventDefault(); return travel(tab, e.shiftKey); }
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const step = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: tab.cols, ArrowUp: -tab.cols, PageDown: tab.cols * 16, PageUp: -tab.cols * 16 }[e.key];
  if (step) { tab.pos = Math.max(0, Math.min(tab.bytes.length, tab.pos + step)); tab.low = false; }
  else if (/^[0-9a-f]$/i.test(e.key)) typeHex(tab, e.key);
  else if (e.key === "Backspace" && tab.pos > 0) { tab.pos--; tab.low = false; tab.over ? splice(tab, tab.pos, 1, [0]) : splice(tab, tab.pos, 1, []); }
  else if (e.key === "Delete" && tab.pos < tab.bytes.length) { tab.over ? splice(tab, tab.pos++, 1, [0]) : splice(tab, tab.pos, 1, []); }
  else return;
  e.preventDefault(); showByte(tab); render();
}

// ---- Divider ----
$(".divider").addEventListener("pointerdown", e => {
  e.preventDefault();
  const box = $(".panels").getBoundingClientRect(), grip = e.currentTarget;
  grip.setPointerCapture(e.pointerId);
  grip.onpointermove = m => { S.split = Math.max(22, Math.min(78, (m.clientX - box.left) / box.width * 100)); $(".panels").style.setProperty("--split", S.split + "%"); };
  grip.onpointerup = grip.onpointercancel = () => { grip.onpointermove = null; render(); };
});

// ---- Things to try, and themes ----
const browserIn = i => { const p = S.panels[i], k = p.tabs.findLastIndex(t => t.type === "browser"); p.at = k; return p.tabs[k]; };
const pick = (tab, path, name) => { visit(tab, path); if (listing(tab).some(n => n.name === name)) { tab.cur = name; tab.sel = new Set([name]); } };
const TRY = {
  view() { S.single = false; browserIn(1); S.active = 0; pick(browserIn(0), HOTEL, "Room Service.json"); act("view"); },
  copy() { S.single = false; visit(browserIn(1), HOME); S.active = 0; pick(browserIn(0), HOTEL, "Guest Ledger 1989.csv"); transfer(false); },
  markdown() {
    S.single = false; browserIn(1); S.active = 0; pick(browserIn(0), [...HOME, "Ghostwood Forest"], "Trail Notes.md"); act("edit");
    act("layout", { v: "Split" });
  },
  hex() {
    S.single = false; browserIn(1); S.active = 0; pick(browserIn(0), TAPES, "Tape 0224 1130.wav"); act("edit");
    const t = tabOf(S.active);
    S.single = true; t.find = { q: "data", hits: [], i: 0 }; render(); findIn(t, 0); render();
  },
  preview() { S.preview = !S.preview; S.single = false; if (narrow()) S.sidebar = false; render(); }
};
document.querySelectorAll("[data-try]").forEach(b => b.addEventListener("click", () => {
  if (S.sheet) answer(S.sheet.buttons.at(-1));
  TRY[b.dataset.try]();
  if (!S.sheet) root.focus({ preventScroll: true });
  const box = root.getBoundingClientRect();
  if (box.bottom < innerHeight * .5 || box.bottom > innerHeight && box.top > innerHeight * .35) root.scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
}));
const themed = [root, ...document.querySelectorAll(".sample")], cards = document.querySelectorAll("[data-pick]");
function setTheme(name) {
  themed.forEach(el => el.dataset.theme = name);
  cards.forEach(c => c.setAttribute("aria-pressed", c.dataset.pick === name));
  document.getElementById("theme-" + name).checked = true;
}
document.querySelectorAll("input[name=theme]").forEach(r => r.addEventListener("change", () => setTheme(r.value)));
cards.forEach(c => c.addEventListener("click", () => setTheme(c.dataset.pick)));
root.addEventListener("scroll", markdownScrolled, true);
let width = 0;
new ResizeObserver(() => { if (root.clientWidth === width) return; const was = width < 620; width = root.clientWidth; if (was !== narrow()) S.sidebar = !narrow(); render(); }).observe(root);
S.sidebar = !narrow();
render();
}
