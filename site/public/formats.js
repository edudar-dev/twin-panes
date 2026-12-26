// Formatting shared by the app mock, the live examples, the page build and the concept page.
const enc = new TextEncoder(), dec = new TextDecoder();
const esc = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
// ---- Pretty printing ----
const tint = (c, s) => `<i class="${c}">${esc(s)}</i>`;
const ELEMENT_NODE = 1, COMMENT_NODE = 8;
const PRETTY = {
  json: t => esc(JSON.stringify(JSON.parse(t), null, 2)).replace(/&#34;((?:(?!&#34;).)*)&#34;(:?)|\b(true|false|null)\b|(?<![\w#])(-?\d+(?:\.\d+)?)(?![\w;])/g,
    (m, s, colon, word, num) => s !== undefined ? `<i class="${colon ? "k" : "s"}">&#34;${s}&#34;</i>${colon}` : word ? `<i class="w">${word}</i>` : `<i class="n">${num}</i>`),
  yaml: t => t.split("\n").map(l => {
    if (/^\s*#/.test(l)) return tint("c", l);
    const m = l.match(/^(\s*)([\w-]+)(:)(.*)$/);
    if (!m) return esc(l);
    const v = m[4], c = /^\s*(true|false)$/.test(v) ? "w" : /^\s*[\d.]+$/.test(v) ? "n" : "s";
    return `${m[1]}${tint("k", m[2])}:${v ? tint(c, v) : ""}`;
  }).join("\n"),
  // Comments, table headers and one `key = value` a line, which is what the samples hold.
  toml: t => t.split("\n").map(l => {
    if (/^\s*#/.test(l)) return tint("c", l);
    if (/^\s*\[/.test(l)) return tint("h", l);
    const m = l.match(/^(\s*[\w.-]+)(\s*=\s*)(.*)$/);
    if (!m) return esc(l);
    const v = m[3], c = /^(true|false)$/.test(v) ? "w" : /^-?[\d.]+$/.test(v) ? "n" : "s";
    return `${tint("k", m[1])}${m[2]}${tint(c, v)}`;
  }).join("\n"),
  xml: t => {
    const doc = new DOMParser().parseFromString(t, "text/xml");
    if (doc.querySelector("parsererror")) throw Error("xml");
    // Comments stay, as do the declarations before the root, which the parser doesn't keep as text.
    const walk = (e, pad) => {
      if (e.nodeType === COMMENT_NODE) return pad + tint("c", `<!--${e.data}-->`);
      const attrs = [...e.attributes].map(a => ` ${tint("w", a.name)}=${tint("s", `"${a.value}"`)}`).join("");
      const nodes = [...e.childNodes].filter(node => node.nodeType === ELEMENT_NODE || node.nodeType === COMMENT_NODE);
      const kids = e.children.length || !e.textContent.trim() ? nodes : [], open = `${pad}&lt;${tint("t", e.tagName)}${attrs}`;
      if (kids.length) return `${open}&gt;\n${kids.map(k => walk(k, pad + "  ")).join("\n")}\n${pad}&lt;/${tint("t", e.tagName)}&gt;`;
      return e.textContent ? `${open}&gt;${esc(e.textContent)}&lt;/${tint("t", e.tagName)}&gt;` : `${open}/&gt;`;
    };
    const prolog = t.slice(0, Math.max(0, t.indexOf(`<${doc.documentElement.tagName}`))).trim();
    return (prolog ? `${tint("k", prolog)}\n` : "") + walk(doc.documentElement, "");
  },
  csv: (t, sep = ",") => {
    const rows = t.trim().split("\n").map(l => sep === "\t" ? l.split("\t")
      : [...l.matchAll(/(?:^|,)(?:"([^"]*)"|([^,]*))/g)].map(m => m[1] ?? m[2]));
    const widths = rows[0].map((_, i) => Math.max(...rows.map(r => (r[i] ?? "").length)));
    return rows.map((r, y) => r.map((v, x) => tint(y ? (x % 2 ? "t" : "") : "h", v.padEnd(widths[x]))).join("  ")).join("\n");
  },
  tsv: t => PRETTY.csv(t, "\t")
};

const numbers = text => Array.from({ length: text.split("\n").length }, (_, i) => i + 1).join("\n");
function inspector(tab) {
  const v = new DataView(new ArrayBuffer(8)), p = tab.pos ?? 0;
  for (let i = 0; i < 8; i++) v.setUint8(i, tab.bytes[p + i] ?? 0);
  const b = v.getUint8(0), utc = s => { const d = new Date(s * 1000); return isNaN(d) ? "" : d.toISOString().slice(0, 19) + "Z"; };
  const rows = [["Binary", b.toString(2).padStart(8, "0").replace(/(.{4})/, "$1 ")], ["Int8", v.getInt8(0)], ["UInt8", b], ["Int16", v.getInt16(0, true)], ["UInt16", v.getUint16(0, true)],
    ["Int32", v.getInt32(0, true)], ["UInt32", v.getUint32(0, true)], ["Int64", v.getBigInt64(0, true)], ["Float32", +v.getFloat32(0, true).toPrecision(6)], ["Float64", +v.getFloat64(0, true).toPrecision(6)], ["Unix time (32-bit)", utc(v.getInt32(0, true))]];
  return `<div class="inspector"><p>Little Endian</p><dl>${rows.map(([k, x]) => `<dt>${k}</dt><dd>${x}</dd>`).join("")}</dl></div>`;
}
function recording() {
  const data = 176400, b = new Uint8Array(44 + data), v = new DataView(b.buffer);
  b.set(enc.encode("RIFF"), 0); v.setUint32(4, 36 + data, true); b.set(enc.encode("WAVEfmt "), 8);
  v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true);
  v.setUint32(24, 44100, true); v.setUint32(28, 88200, true); v.setUint16(32, 2, true); v.setUint16(34, 16, true);
  b.set(enc.encode("data"), 36); v.setUint32(40, data, true);
  for (let i = 0; i < data / 2; i++) v.setInt16(44 + i * 2, Math.sin(i / 14) * 900 * Math.min(1, i / 400) * (1 - i * 2 / data), true);
  return b;
}

// ---- Markdown: source colors and a small GitHub-flavored renderer ----
const inline = (s, code, strong, em, gone, link, image) => esc(s).replace(/`([^`]+)`|\*\*([^*]+)\*\*|\*([^*]+)\*|~~([^~]+)~~|(!?)\[([^\]]+)\]\(([^)\s]+)\)/g,
  (all, a, b, c, d, bang, e, f) => a !== undefined ? code(a) : b !== undefined ? strong(b) : c !== undefined ? em(c) : d !== undefined ? gone(d) : bang ? image(e, f) : link(e, f));
const sourceLink = (label, url) => `[<i class="k">${label}</i>](<i class="t">${url}</i>)`;
const spans = s => inline(s, a => `<i class="s">\`${a}\`</i>`, a => `<i class="h">**${a}**</i>`, a => `<i class="em">*${a}*</i>`, a => `<i class="c">~~${a}~~</i>`, sourceLink, (a, b) => `!${sourceLink(a, b)}`);
const MARKER = /^(\s*)([-*+]|\d+\.)( \[[ xX]\])?( .*)$/;
function markdownSource(text) {
  let fenced = false;
  return text.split("\n").map(l => {
    if (/^```/.test(l)) { fenced = !fenced; return tint("s", l); }
    if (fenced) return tint("s", l);
    if (/^#{1,6} /.test(l)) return tint("k h", l);
    if (/^>/.test(l) || /^-{3,}$/.test(l)) return tint("c", l);
    const m = l.match(MARKER);
    return m ? `${m[1]}${tint("n", m[2] + (m[3] ?? ""))}${spans(m[4])}` : spans(l);
  }).join("\n") + "\n";
}
/** The tags a preview may swap: how it marks up a heading, a link and an image. */
const TAGS = { heading: (level, html) => `<div class="h${level}">${html}</div>`, link: label => `<u>${label}</u>`, image: alt => `!<u>${alt}</u>` };
const cells = l => l.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
// A box drawing falls apart when its lines wrap; commands and code may.
const fence = code => `<pre${/[\u2500-\u257f]/.test(code) ? ' class="drawing"' : ""}>${esc(code)}</pre>`;
function markdownPreview(text, tags) {
  const { heading, link, image } = { ...TAGS, ...tags };
  const rich = s => inline(s, a => `<code>${a}</code>`, a => `<strong>${a}</strong>`, a => `<em>${a}</em>`, a => `<del>${a}</del>`, link, image);
  const lines = text.split("\n"), out = [];
  const take = test => { const got = []; while (lines.length && test(lines[0])) got.push(lines.shift()); return got; };
  while (lines.length) {
    const l = lines[0], head = l.match(/^(#{1,6}) (.*)$/);
    if (!l.trim()) lines.shift();
    else if (head) { lines.shift(); out.push(heading(head[1].length, rich(head[2]))); }
    else if (/^```/.test(l)) { lines.shift(); out.push(fence(take(x => !/^```/.test(x)).join("\n"))); lines.shift(); }
    else if (/^-{3,}$/.test(l)) { lines.shift(); out.push("<hr>"); }
    else if (/^>/.test(l)) out.push(`<blockquote>${rich(take(x => /^>/.test(x)).map(x => x.replace(/^> ?/, "")).join(" "))}</blockquote>`);
    else if (l.includes("|") && /^[\s|:-]+$/.test(lines[1] ?? "") && lines[1].includes("-")) {
      const [top, , ...body] = take(x => x.includes("|")).map(cells);
      out.push(`<table><tr>${top.map(c => `<th>${rich(c)}</th>`).join("")}</tr>${body.map(r => `<tr>${top.map((_, i) => `<td>${rich(r[i] ?? "")}</td>`).join("")}</tr>`).join("")}</table>`);
    } else if (MARKER.test(l)) {
      const tag = /^\s*\d/.test(l) ? "ol" : "ul";
      out.push(`<${tag}>${take(x => MARKER.test(x)).map(x => { const m = x.match(MARKER); return m[3] ? `<li class="task"><b class="box${/x/i.test(m[3]) ? " done" : ""}"></b>${rich(m[4].trim())}</li>` : `<li>${rich(m[4].trim())}</li>`; }).join("")}</${tag}>`);
    } else out.push(`<p>${rich(take(x => x.trim() && !/^(#{1,6} |```|>)/.test(x) && !MARKER.test(x)).join(" ") || lines.shift())}</p>`);
  }
  return out.join("\n");
}
const LAYOUTS = [["Source", "M2 3h12M2 6.3h8M2 9.7h12M2 13h6"], ["Split", "M1.5 2.5h13v11h-13zM8 2.5v11"], ["Preview", "M3 1.5h10v13H3zM5.5 5h5M5.5 8h5M5.5 11h3"]];
const layoutPicker = on => `<span class="seg layouts" role="group" aria-label="Markdown layout">${LAYOUTS.map(([name, d]) => `<button type="button" data-act="layout" data-v="${name}" aria-pressed="${name === on}" aria-label="${name}" title="${name}"><svg viewBox="0 0 16 16" width="15" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><path d="${d}"/></svg></button>`).join("")}</span>`;
function markdownView(text, layout, id, label, keep = "md") {
  return `<div class="md" data-layout="${layout}"><div class="source" data-keep="${keep}"><div class="nums" aria-hidden="true">${numbers(text)}</div><div class="stack"><pre aria-hidden="true">${markdownSource(text)}</pre><textarea id="${id}" wrap="off" spellcheck="false" autocapitalize="off" autocomplete="off" aria-label="${esc(label)}">${esc(text)}</textarea></div></div><div class="rendered" tabindex="0" role="document" aria-label="Preview">${markdownPreview(text)}</div></div>`;
}
/** Redraws the colors, line numbers and preview around a Markdown text area after an edit. */
function markdownEdited(area) {
  const md = area.closest(".md");
  md.querySelector(".nums").textContent = numbers(area.value);
  md.querySelector(".stack pre").innerHTML = markdownSource(area.value);
  md.querySelector(".rendered").innerHTML = markdownPreview(area.value);
}
/** Keeps the two sides of a split at the same relative place; the side being scrolled leads. */
function markdownScrolled(e) {
  const md = e.target.closest?.(".md"), from = e.target;
  if (!md || !from.matches(".source, .rendered")) return;
  if (md.echo === from) { md.echo = null; return; }
  const to = from.matches(".source") ? md.querySelector(".rendered") : md.querySelector(".source");
  const top = from.scrollTop / Math.max(1, from.scrollHeight - from.clientHeight) * (to.scrollHeight - to.clientHeight);
  if (Math.abs(to.scrollTop - top) > 1) { md.echo = to; to.scrollTop = top; }
}
const TRAIL = `# Trail notes

Marker 7 is **down**.
Go *left* at the old fir.

## Pack

- [x] Flashlight
- [x] Thermos
- [ ] Second flashlight

| Marker | State |
|--------|-------|
| 6      | fine  |
| 7      | down  |

> Turn back before dark.
`;

export { MARKER, PRETTY, TRAIL, dec, enc, esc, inspector, layoutPicker, markdownEdited, markdownPreview, markdownScrolled, markdownView, numbers, recording };
