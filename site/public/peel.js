// The link works on its own. Only ordinary, same-tab activation turns the page.
const link = document.querySelector(".peel");
const frame = document.querySelector(".frame");
const motion = matchMedia("(prefers-reduced-motion: no-preference)");
const navigationGrace = 1200;
let turn, fallback;

function reset() {
  clearTimeout(fallback);
  turn?.cancel();
  turn = undefined;
  document.body.classList.remove("turning");
}

window.addEventListener("pagehide", reset);
// Back can restore both focus and the pointer over the corner. Wait for fresh input.
window.addEventListener("pageshow", event => {
  if (!event.persisted && performance.getEntriesByType("navigation")[0]?.type !== "back_forward") return;
  link.classList.add("restored");
});
link.addEventListener("pointermove", () => link.classList.remove("restored"));
link.addEventListener("focus", () => link.classList.remove("restored"));
link.addEventListener("blur", () => link.classList.remove("restored"));
link.addEventListener("click", event => {
  if (!motion.matches || event.defaultPrevented || event.button !== 0 ||
      event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;

  event.preventDefault();
  if (turn) return;
  document.body.classList.add("turning");
  // The diagonal sweeps across the viewport, even if the visitor scrolled the page.
  const top = window.scrollY;
  const bottom = top + window.innerHeight;
  turn = frame.animate([
    { clipPath: "polygon(0 0, 100% 0, 100% 100%, 0 100%)" },
    { clipPath: `polygon(0 0, 100% 0, 100% ${top}px, 0 ${bottom}px)` },
    { clipPath: `polygon(0 0, 100% 0, 100% 0, 0 ${top}px)` }
  ], { duration: 480, easing: "ease-in-out", fill: "forwards" });
  turn.onfinish = () => {
    // Stopping a navigation never fires pagehide. Give the visitor the page back.
    fallback = setTimeout(reset, navigationGrace);
    location.assign(link.href);
  };
});

link.classList.add("ready");
