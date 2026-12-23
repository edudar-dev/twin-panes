// A stand-in for the few DOM features the app mock uses, so that it can be driven in Node.

function element() {
  const found = new Map(), handlers = {}, attributes = {};
  let html = "";
  const el = {
    writes: 0, value: "", textContent: "", hidden: false, scrollTop: 0, clientWidth: 1000, clientHeight: 400,
    dataset: {}, style: { setProperty() {} }, classList: { add() {}, toggle() {}, remove() {} },
    lastElementChild: { style: {}, innerHTML: "" },
    get innerHTML() { return html; },
    set innerHTML(value) { html = value; el.writes++; },
    querySelector(selector) {
      // The hex view exists only while the panel's markup contains one.
      if (selector === ".hex" && !found.get(".view")?.innerHTML.includes('class="hex"')) return null;
      if (!found.has(selector)) found.set(selector, Object.assign(element(), { id: selector.match(/#([\w-]+)$/)?.[1] ?? "" }));
      return found.get(selector);
    },
    querySelectorAll: () => [],
    addEventListener(type, handler) { handlers[type] = handler; },
    fire(type, event) { handlers[type]?.(event); },
    setAttribute(name, value) { attributes[name] = String(value); },
    getAttribute: name => attributes[name] ?? null,
    removeAttribute(name) { delete attributes[name]; },
    getBoundingClientRect: () => ({ top: 0, bottom: 0, left: 0, width: 1000 }),
    matches: () => false, contains: () => true, focus() { document.activeElement = el; }, setSelectionRange() {}, scrollIntoView() {}
  };
  return el;
}

let mounts = 0;

/** Loads a fresh copy of the app mock and returns ways to drive it and to see what it draws. */
export async function mountMock() {
  const body = element();
  const tries = ["view", "copy", "markdown", "hex", "preview"].map(name => Object.assign(element(), { dataset: { try: name } }));
  Object.assign(globalThis, {
    innerHeight: 800,
    matchMedia: () => ({ matches: true }),
    ResizeObserver: class { observe() {} },
    document: {
      activeElement: null,
      getElementById: id => body.querySelector("#" + id),
      querySelector: selector => body.querySelector(selector),
      querySelectorAll: selector => selector === "[data-try]" ? tries : []
    }
  });
  await import("./public/mock.js?mount=" + ++mounts);
  const root = body.querySelector("#app");
  const $ = selector => root.querySelector(selector);
  const panel = i => Object.assign(element(), { dataset: { i: String(i) } });
  const click = (dataset, i) => root.fire("click", {
    preventDefault() {},
    target: {
      matches: () => false,
      closest: selector => selector === ".sheet" ? dataset.act === "answer" || null
        : selector === ".panel" ? (i === undefined ? null : panel(i))
        : selector.startsWith("[data-act], ") ? { dataset, tagName: "BUTTON" } : null
    }
  });
  return {
    root,
    $,
    view: i => $(`.panel[data-i="${i}"] .view`).innerHTML,
    tabs: i => $(`.panel[data-i="${i}"] .tabs`).innerHTML,
    status: i => $(`.panel[data-i="${i}"] .status`).innerHTML,
    said: () => body.querySelector(".say").textContent,
    click,
    clickRow: (i, name) => click({ row: name, panel: String(i) }, i),
    try: name => tries.find(button => button.dataset.try === name).fire("click", {}),
    key(key, modifiers = {}, target = root) {
      root.fire("keydown", { key, target, preventDefault() {}, ...modifiers });
    },
    area: i => $(`.panel[data-i="${i}"] #mock-text`),
    type(text, i = 1) {
      const area = Object.assign($(`.panel[data-i="${i}"] #mock-text`), { value: text, previousElementSibling: {} });
      area.closest = () => null;
      root.fire("input", { target: area });
      return area;
    },
    async answer(button, text) {
      if (text !== undefined) $("#mock-sheet").value = text;
      click({ act: "answer", v: button });
      await new Promise(setImmediate);
    }
  };
}
