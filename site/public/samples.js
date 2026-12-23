import { inspector, recording, markdownEdited, markdownScrolled } from "./formats.js";
{
// The live examples: a Markdown split to type in and a handful of bytes to inspect.
const trail = document.getElementById("trail");
trail.addEventListener("input", e => markdownEdited(e.target));
trail.addEventListener("scroll", markdownScrolled, true);
trail.addEventListener("click", e => {
  const pick = e.target.closest("[data-act=layout]");
  if (!pick) return;
  trail.querySelector(".md").dataset.layout = pick.dataset.v;
  trail.querySelectorAll("[data-act=layout]").forEach(b => b.setAttribute("aria-pressed", b === pick));
});
const wave = document.getElementById("wave"), grid = wave.querySelector(".bytes"), tape = recording();
const COUNT = grid.querySelectorAll("[data-b]").length / 2;
let pos = +grid.querySelector(".at").dataset.b;
function choose(i) {
  pos = Math.max(0, Math.min(COUNT - 1, i));
  grid.querySelectorAll("[data-b]").forEach(b => b.classList.toggle("at", +b.dataset.b === pos));
  wave.querySelector(".inspector").outerHTML = inspector({ bytes: tape, pos });
  wave.querySelector(".status").textContent = `Offset 0x${pos.toString(16).toUpperCase()} (${pos}) · Read-only`;
}
grid.addEventListener("pointerdown", e => { const b = e.target.closest("[data-b]"); if (b) choose(+b.dataset.b); });
grid.addEventListener("keydown", e => {
  const step = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: 8, ArrowUp: -8 }[e.key];
  if (step && !e.metaKey && !e.ctrlKey) { e.preventDefault(); choose(pos + step); }
});
}
