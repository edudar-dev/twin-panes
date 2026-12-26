// A small DOM for the concept page, so that its whole mock can be driven in Node: it parses the
// markup that the page and its script write, finds elements by the selectors they use and passes
// events along as a browser does. It has no layout, so whatever isn't hidden has a box.
import { readFileSync } from "node:fs";

const VOID = new Set(["br", "hr", "img", "input", "link", "meta"]);
const RAW = new Set(["script", "style", "textarea"]);
const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: "\"", nbsp: "\u00a0" };
const unescape = text => text.replace(/&(#x?[\da-f]+|\w+);/gi, (all, name) => name[0] !== "#" ? ENTITIES[name] ?? all
  : String.fromCodePoint(name[1] === "x" ? parseInt(name.slice(2), 16) : Number(name.slice(1))));
const TOKEN = /<!--[\s\S]*?-->|<![^>]*>|<\/([\w-]+)\s*>|<([\w-]+)((?:\s+[^\s"'>/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'>]+))?)*)\s*(\/?)>|[^<]+|</g;
const ATTRIBUTE = /([^\s"'>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;

export function parse(html) {
  const root = new Element("fragment");
  const open = [root];
  let from = 0;
  for (const token = new RegExp(TOKEN); (token.lastIndex = from) < html.length;) {
    const [all, closing, tag, attributes, selfClosed] = token.exec(html);
    from = token.lastIndex;
    const parent = open.at(-1);
    if (closing) {
      const at = open.findLastIndex(element => element.tagName === closing.toUpperCase());
      if (at > 0) open.length = at;
    } else if (tag) {
      const element = new Element(tag);
      for (const [, name, double, single, bare] of attributes.matchAll(ATTRIBUTE)) element.setAttribute(name, unescape(double ?? single ?? bare ?? ""));
      parent.append(element);
      if (RAW.has(tag)) {
        const end = html.indexOf(`</${tag}>`, from);
        element.append(unescape(html.slice(from, end)));
        from = end + tag.length + 3;
      } else if (!selfClosed && !VOID.has(tag)) open.push(element);
    } else if (!all.startsWith("<!")) parent.append(unescape(all));
  }
  return root.childNodes;
}

/** Whether the element is what one compound selector, such as `a.crumb[data-x="1"]:not([hidden])`, asks. */
function fits(element, compound) {
  if (compound === "*") return true;
  const parts = compound.match(/:not\([^)]*\)|:[\w-]+|\[[^\]]*\]|[#.]?[\w-]+/g);
  return parts.every(part => {
    if (part.startsWith(":not(")) return !fits(element, part.slice(5, -1));
    if (part === ":popover-open") return false;
    if (part[0] === "#") return element.id === part.slice(1);
    if (part[0] === ".") return element.classList.contains(part.slice(1));
    if (part[0] !== "[") return element.tagName === part.toUpperCase();
    const [, name, value] = part.match(/^\[([\w-]+)(?:="([^"]*)")?\]$/);
    return value === undefined ? element.hasAttribute(name) : element.getAttribute(name) === value;
  });
}

/** Whether the element fits any selector of a list, with descendant and child combinators. */
function matches(element, selectors) {
  return selectors.split(",").some(selector => {
    const steps = selector.trim().replace(/\s*>\s*/g, " >").split(/\s+/);
    const climb = (node, at) => {
      if (at < 0) return true;
      const child = steps[at + 1].startsWith(">");
      for (let up = node.parentElement; up; up = child ? null : up.parentElement) {
        if (fits(up, steps[at].replace(">", "")) && climb(up, at - 1)) return true;
      }
      return false;
    };
    return fits(element, steps.at(-1).replace(">", "")) && climb(element, steps.length - 2);
  });
}

export class Target {
  listeners = [];
  addEventListener(type, handler, options) {
    this.listeners.push({ type, handler, capture: options === true || Boolean(options?.capture) });
  }
}

/** Passes an event down to its target and back up, as far as it bubbles. */
export function dispatch(target, type, init = {}, bubbles = true) {
  const event = {
    type, target, defaultPrevented: false, stopped: false, timeStamp: 0, detail: 0,
    altKey: false, ctrlKey: false, metaKey: false, shiftKey: false, repeat: false,
    preventDefault() { event.defaultPrevented = true; },
    stopPropagation() { event.stopped = true; },
    ...init
  };
  const above = [];
  for (let node = target.parentElement; node; node = node.parentElement) above.push(node);
  above.push(...[globalThis.document, globalThis.window].slice(target === globalThis.window ? 2 : 0));
  const hear = (node, capture) => {
    if (event.stopped) return;
    for (const listener of node.listeners.filter(each => each.type === type && (capture === undefined || each.capture === capture))) {
      listener.handler.call(node, event);
    }
  };
  for (const node of above.toReversed()) hear(node, true);
  hear(target);
  if (bubbles) for (const node of above) hear(node, false);
  return event;
}

const dashed = name => name.replace(/[A-Z]/g, letter => `-${letter.toLowerCase()}`);

export class Element extends Target {
  attributes = new Map();
  childNodes = [];
  parentElement = null;
  scrollTop = 0;
  scrollLeft = 0;
  clientWidth = 1000;
  offsetWidth = 10;
  offsetHeight = 10;
  style = { setProperty(name, value) { this[name] = value; } };

  constructor(tag) {
    super();
    this.tagName = tag.toUpperCase();
  }

  get children() { return this.childNodes.filter(node => node instanceof Element); }
  get firstChild() { return this.childNodes[0]; }
  // Each child a line high, which is all the layout the hex view's rows need.
  get scrollHeight() { return this.children.length * 20; }
  get isConnected() { return globalThis.document.documentElement.contains(this); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  hasAttribute(name) { return this.attributes.has(name); }
  removeAttribute(name) { this.attributes.delete(name); }
  toggleAttribute(name, on = !this.hasAttribute(name)) { on ? this.setAttribute(name, "") : this.removeAttribute(name); }

  get classList() {
    const names = () => new Set(this.className.split(/\s+/).filter(Boolean));
    const change = edit => {
      const next = names();
      edit(next);
      this.className = [...next].join(" ");
    };
    return {
      contains: name => names().has(name),
      add: name => change(set => set.add(name)),
      remove: name => change(set => set.delete(name)),
      toggle: (name, on = !names().has(name)) => change(set => (on ? set.add(name) : set.delete(name)))
    };
  }
  get dataset() {
    return new Proxy({}, {
      get: (_, name) => this.getAttribute(`data-${dashed(name)}`) ?? undefined,
      set: (_, name, value) => { this.setAttribute(`data-${dashed(name)}`, value); return true; }
    });
  }

  get value() { return this.typed ?? (this.tagName === "TEXTAREA" ? this.textContent : this.getAttribute("value") ?? ""); }
  set value(text) { this.typed = String(text); }

  get textContent() { return this.childNodes.map(node => (node instanceof Element ? node.textContent : node.text)).join(""); }
  set textContent(text) { this.replaceChildren(String(text)); }
  set innerHTML(html) { this.replaceChildren(...parse(html)); }

  adopt(node) {
    if (node instanceof Element) node.remove();
    const child = typeof node === "string" ? { text: node } : node;
    child.parentElement = this;
    return child;
  }
  append(...nodes) { this.childNodes.push(...nodes.map(node => this.adopt(node))); }
  /** A deep copy, as the wipe takes of the window. */
  cloneNode() {
    const copy = new Element(this.tagName);
    copy.attributes = new Map(this.attributes);
    copy.append(...this.childNodes.map(node => (node instanceof Element ? node.cloneNode() : node.text)));
    return copy;
  }
  appendChild(node) { this.append(node); return node; }
  replaceChildren(...nodes) {
    for (const child of this.childNodes) child.parentElement = null;
    this.childNodes = [];
    this.append(...nodes);
    dropLostFocus();
  }
  remove() {
    const siblings = this.parentElement?.childNodes;
    if (!siblings) return;
    siblings.splice(siblings.indexOf(this), 1);
    this.parentElement = null;
    dropLostFocus();
  }
  after(node) {
    const adopted = this.parentElement.adopt(node);
    this.parentElement.childNodes.splice(this.parentElement.childNodes.indexOf(this) + 1, 0, adopted);
  }

  contains(node) {
    for (let up = node; up; up = up.parentElement) if (up === this) return true;
    return false;
  }
  matches(selector) { return matches(this, selector); }
  closest(selector) {
    for (let up = this; up; up = up.parentElement) if (up.matches(selector)) return up;
    return null;
  }
  querySelectorAll(selector) {
    return this.children.flatMap(child => [...(child.matches(selector) ? [child] : []), ...child.querySelectorAll(selector)]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] ?? null; }

  getBoundingClientRect() { return { left: 0, top: 0, right: 1000, bottom: 800, width: 1000, height: 800 }; }
  getClientRects() { return this.closest("[hidden]") ? [] : [this.getBoundingClientRect()]; }
  get focusable() {
    return (["BUTTON", "INPUT", "TEXTAREA", "SUMMARY"].includes(this.tagName) || this.hasAttribute("tabindex") ||
      (this.tagName === "A" && this.hasAttribute("href"))) && !this.closest("[hidden]") && !this.closest("[inert]");
  }
  focus() {
    const { document } = globalThis;
    const last = document.activeElement;
    if (!this.focusable || last === this) return;
    document.activeElement = this;
    if (last && last !== document.body) {
      dispatch(last, "blur", { relatedTarget: this }, false);
      dispatch(last, "focusout", { relatedTarget: this });
    }
    dispatch(this, "focus", { relatedTarget: last }, false);
    dispatch(this, "focusin", { relatedTarget: last });
  }
  click(init) {
    this.focus();
    return dispatch(this, "click", init);
  }
  select() {}
  setSelectionRange(start, end) { this.selection = [start, end]; }
  scrollIntoView() { this.broughtIntoView = true; }
}

/** What had the keyboard is gone from the page, so the page has it. */
function dropLostFocus() {
  const { document } = globalThis;
  if (document?.activeElement && !document.activeElement.isConnected) document.activeElement = document.body;
}

// Attributes that are also properties of their names.
for (const [property, name] of [["id", "id"], ["className", "class"], ["title", "title"], ["type", "type"], ["href", "href"], ["placeholder", "placeholder"], ["target", "target"], ["rel", "rel"]]) {
  Object.defineProperty(Element.prototype, property, {
    get() { return this.getAttribute(name) ?? ""; },
    set(value) { this.setAttribute(name, value); }
  });
}
for (const name of ["hidden", "checked", "inert"]) {
  Object.defineProperty(Element.prototype, name, {
    get() { return this.hasAttribute(name); },
    set(value) { this.toggleAttribute(name, Boolean(value)); }
  });
}
Object.defineProperty(Element.prototype, "tabIndex", {
  get() { return Number(this.getAttribute("tabindex") ?? -1); },
  set(value) { this.setAttribute("tabindex", value); }
});

const PAGE = readFileSync(new URL("./public/concept/index.html", import.meta.url), "utf8");
const later = globalThis.setTimeout;
let mounts = 0;

/**
 * Loads a fresh copy of the concept's mock in a window `width` pixels wide, at the address
 * `hash`, inside another page's `frameElement` if there is one, and returns ways to drive it
 * and to see what it shows.
 */
export async function mountConcept({ width = 1280, hash = "", platform = "MacIntel", frameElement = null } = {}) {
  const html = parse(PAGE).find(node => node.tagName === "HTML");
  const body = html.children.find(node => node.tagName === "BODY");
  const window = Object.assign(new Target(), { innerWidth: width, innerHeight: 800, devicePixelRatio: 2, frameElement });
  window.dispatchEvent = event => dispatch(window, event.type);
  const document = Object.assign(new Target(), {
    documentElement: html, body, activeElement: body, hidden: false,
    createElement: tag => new Element(tag),
    createRange: () => ({ selectNodeContents() {}, getClientRects: () => [{ left: 0, top: 0, right: 90, bottom: 10, width: 90 }] }),
    createElementNS: (_, tag) => new Element(tag),
    getElementById: id => html.querySelector(`#${id}`),
    querySelector: selector => html.querySelector(selector),
    querySelectorAll: selector => html.querySelectorAll(selector)
  });
  const location = { pathname: "/concept/", search: "", hash };
  const entries = [{ hash, state: null }];
  let at = 0;
  // As in a browser, an entry made without an address keeps the one there.
  const entry = (state, url = location.hash) => ({ hash: url.startsWith("#") ? url : "", state });
  const arrive = () => {
    location.hash = entries[at].hash;
    dispatch(window, "popstate");
  };
  const travel = step => {
    at = Math.min(Math.max(at + step, 0), entries.length - 1);
    arrive();
  };
  const history = {
    get state() { return entries[at].state; },
    pushState(state, _, url) {
      entries.splice(++at, entries.length, entry(state, url));
      location.hash = entries[at].hash;
    },
    replaceState(state, _, url) {
      entries[at] = entry(state, url);
      location.hash = entries[at].hash;
    }
  };
  const copied = [];
  const watched = [];
  const observer = class {
    constructor(heard) { this.heard = heard; }
    observe(element) { watched.push({ element, observer: this }); }
    disconnect() {
      for (let at = watched.length - 1; at >= 0; at--) if (watched[at].observer === this) watched.splice(at, 1);
    }
  };
  Object.assign(globalThis, {
    window, document, location, history, Element,
    ResizeObserver: observer, MutationObserver: observer,
    requestAnimationFrame: () => 0,
    // A message's timer mustn't keep the tests waiting.
    setTimeout: (run, ms) => later(run, ms).unref()
  });
  Object.defineProperty(globalThis, "navigator", {
    configurable: true,
    value: { platform, clipboard: { writeText: async text => { copied.push(text); } } }
  });
  await import(`./public/concept/concept.js?mount=${++mounts}`);

  const $ = selector => document.querySelector(selector);
  const rows = side => $(`#${side}-tbody`)?.children ?? [];
  return {
    $,
    root: () => document.documentElement,
    $$: selector => document.querySelectorAll(selector),
    active: () => document.activeElement,
    address: () => location.hash,
    entries: () => entries.length,
    back: () => travel(-1),
    forward: () => travel(1),
    /** A visitor edits the address or follows a link to it. */
    go(address) {
      history.pushState(null, "", address);
      arrive();
    },
    copied,
    /** The element gets a new width, and whoever watches its size hears of it. */
    resize(element, width) {
      element.clientWidth = width;
      for (const each of watched.filter(each => each.element === element)) each.observer.heard([]);
    },
    names: side => rows(side).map(row => row.dataset.name),
    selected: side => rows(side).find(row => row.classList.contains("selected"))?.dataset.name,
    row: (side, name) => rows(side).find(row => row.dataset.name === name),
    /** Clicks an element, given or selected, as a mouse would. */
    click(element, init) {
      return (typeof element === "string" ? $(element) : element).click({ detail: 1, ...init });
    },
    fire: (element, type, init) => dispatch(element, type, init),
    /** A key pressed where the focus is; returns the event, to see if the page took it. */
    key: (key, init) => dispatch(document.activeElement, "keydown", { key, ...init }),
    keyup: (key, init) => dispatch(document.activeElement, "keyup", { key, ...init })
  };
}
