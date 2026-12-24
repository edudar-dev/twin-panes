{
// A file tree hangs from each end of every `.row` in `.frame`: one row per entry, stepping outward. Decorative.
// The current site's rows are its sections, and the concept's are boxes beside its window. A layout with
// wider sides can set `--tree-reach` and `--tree-indent`, the most they reach and indent in pixels, and
// `--tree-spread`, the share of a side that one indent takes.
const still = matchMedia("(prefers-reduced-motion: reduce)");
const frame = document.querySelector(".frame"), NS = "http://www.w3.org/2000/svg";
const noise = seed => () => (seed = seed * 16807 % 2147483647) / 2147483647;
const LINE = 36, REACH = 740, INDENT = 64, SPREAD = .1, CYCLE = 18000, ROOT = 5;
// How likely an entry is to be a folder with contents, by depth.
const NESTING = [1, .85, .7, .6, .5, .5, .5, .5];
function tree(svg, left) {
  const w = svg.getBoundingClientRect().width, top = frame.getBoundingClientRect().top;
  svg.replaceChildren();
  if (w < 40) return;
  const style = getComputedStyle(svg), set = (name, usual) => parseFloat(style.getPropertyValue(name)) || usual;
  const X = d => left ? w - d : d, out = [];
  const reach = Math.min(w, set("--tree-reach", REACH)), indent = Math.max(18, Math.min(set("--tree-indent", INDENT), w * set("--tree-spread", SPREAD)));
  const line = d => out.push(`<path d="${d}" fill="none" stroke="var(--tree)"/>`);
  // Icons and names are hairlines, so the trees stay behind the text. `d` is the edge nearest the content.
  const icon = (d, y, folder, color) => { const x = left ? X(d + (folder ? 13 : 9)) : X(d); out.push(`<path d="${folder ? `M${x + .5} ${y + 5}v-10h4l1.5 2h6.5v8z` : `M${x + .5} ${y + 5.5}v-11h5l3 3v8z`}" fill="none" stroke="${color}"/>`); };
  const label = (d, y, width, color) => out.push(`<path d="M${X(d)} ${y}H${X(d + width)}" fill="none" stroke="${color}" stroke-dasharray="${Math.round(width * .6)} 4"/>`);
  const rows = [...document.querySelectorAll(".row")].map(r => r.getBoundingClientRect());
  const stops = [];
  rows.forEach((r, k) => {
    const rnd = noise((left ? 4177 : 9391) + k * 613), between = (a, b) => a + rnd() * (b - a), leaves = [];
    const y = Math.round(r.top - top) + .5, total = Math.floor((r.height - 40) / LINE);
    if (total < 1) return;
    let row = 0;
    // Lists `count` rows below the folder whose icon is centered on (trunk, y0); a folder's own rows follow it.
    const list = (trunk, y0, count, depth, trail) => {
      const x = Math.round(trunk + indent * between(.75, 1.35)), stop = row + count;
      let last = y0;
      while (row < stop) {
        const at = y + ++row * LINE, rest = stop - row, path = [...trail, [trunk, at], [x, at]];
        const name = Math.round(between(16, 24 + Math.min(74, w * .13)));
        last = at;
        line(`M${X(trunk)} ${at}H${X(x)}`);
        if (rest > 1 && x + indent + 20 < reach && rnd() < (NESTING[depth] ?? 0)) {
          icon(x + 3, at, true, "var(--branch)"); label(x + 21, at, name, "var(--branch)");
          const inside = depth ? Math.round(between(2, 11 - depth)) : rest < 9 ? rest : Math.round(rest * between(.4, .65));
          list(x + 9.5, at + 5, Math.min(rest, inside), depth + 1, [...path, [x + 9.5, at]]);
          if (!depth) row++; // A gap between top-level folders.
        } else leaves.push({ path, name, far: x / reach });
      }
      line(`M${X(trunk)} ${y0}V${last}`);
    };
    list(ROOT + 8.5, y + 8, total, 0, [[ROOT + 8.5, y]]);
    // The file on the move sits part-way out, where the tree is still clear.
    const moving = leaves.toSorted((a, b) => Math.abs(a.far - .34) - Math.abs(b.far - .34))[0];
    for (const leaf of leaves) {
      const [end, at] = leaf.path.at(-1), fill = leaf === moving ? "var(--warm)" : "var(--tree)";
      icon(end + 3, at, false, fill); label(end + 18, at, leaf.name, fill);
    }
    // The root folder, marked "/", joins the section rule to its tree.
    line(`M${X(0)} ${y}H${X(ROOT)}`);
    const edge = left ? w - ROOT - 18 : ROOT, on = y - .5;
out.push(`<path d="M${edge + .5} ${on + 7.5}v-15h6l2 2.5h8.5v12.5z" fill="var(--page)" stroke="var(--branch)"/><path d="M${edge + 11} ${on - 1.5}l-4 7" stroke="var(--branch)" fill="none"/>`);
    const [end, at] = moving.path.at(-1);
    stops.push([...moving.path, [end + 8, at]]);
  });
  svg.innerHTML = out.join("");
  if (still.matches) return;
  stops.forEach((route, k) => {
    const dot = document.createElementNS(NS, "rect");
    for (const [a, v] of [["x", -3.5], ["y", -4.5], ["width", 7], ["height", 9], ["fill", "var(--page)"], ["stroke", "var(--warm)"]]) dot.setAttribute(a, v);
    svg.append(dot);
    const path = left ? route.toReversed() : route, run = [0];
    for (let i = 1; i < path.length; i++) run.push(run[i - 1] + Math.abs(path[i][0] - path[i - 1][0]) + Math.abs(path[i][1] - path[i - 1][1]));
    const at = ([d, y]) => `translate(${X(d)}px,${y}px)`, t0 = k * .19 % .55 + (left ? 0 : .19), span = .17;
    const frames = [{ offset: 0, opacity: 0, transform: at(path[0]) }, { offset: t0, opacity: 0, transform: at(path[0]) },
      ...path.map((p, i) => ({ offset: t0 + .01 + span * run[i] / run.at(-1), opacity: .95, transform: at(p) })),
      { offset: t0 + span + .025, opacity: 0, transform: at(path.at(-1)) }, { offset: 1, opacity: 0, transform: at(path.at(-1)) }];
    dot.animate(frames, { duration: CYCLE, iterations: Infinity }).startTime = 0;
  });
}
const draw = () => { tree(document.querySelector(".tree-left"), true); tree(document.querySelector(".tree-right"), false); };
new ResizeObserver(draw).observe(frame);
still.addEventListener("change", draw);
}
