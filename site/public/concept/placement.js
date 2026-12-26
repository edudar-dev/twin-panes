// Where X-ray's tags go: each near the dot on its part, inside the window, and clear of the
// other tags, dots and leader lines. Plain rectangles in, plain rectangles out.

/** How far a tag may stand from its dot, nearest first. */
const DISTANCES = [12, 32, 52, 72, 92, 112, 132];
/** How far a tag beside its dot's middle reaches past the dot. */
const OVERHANG = 10;
/** The space kept between tags and around a dot, and between tags and the window's edge. */
const GAP = 3;
/** How far apart the lanes over a row of keys are, and how far the first is from the dots. */
const LANE_GAP = 4;
const FIRST_LANE = 9;
/** The points tried along a leader for a tag in its way. */
const LEADER_STEPS = 24;

const overlaps = (a, b) => a.x < b.x + b.width + GAP && b.x < a.x + a.width + GAP
  && a.y < b.y + b.height + GAP && b.y < a.y + a.height + GAP;
const near = (box, { x, y }) => x >= box.x - GAP && x <= box.x + box.width + GAP
  && y >= box.y - GAP && y <= box.y + box.height + GAP;
const clamp = (value, min, max) => Math.min(Math.max(value, min), max);

/** The rectangle pushed back inside `bounds`, or null if it's larger than them. */
function fitted({ x, y, width, height }, bounds) {
  if (width > bounds.width - 2 * GAP || height > bounds.height - 2 * GAP) return null;
  return {
    x: clamp(x, bounds.x + GAP, bounds.x + bounds.width - GAP - width),
    y: clamp(y, bounds.y + GAP, bounds.y + bounds.height - GAP - height),
    width, height
  };
}

function crosses(dot, end, box) {
  for (let i = 0; i <= LEADER_STEPS; i++) {
    const t = i / LEADER_STEPS;
    if (near(box, { x: dot.x + (end.x - dot.x) * t, y: dot.y + (end.y - dot.y) * t })) return true;
  }
  return false;
}

/** The rectangles a tag of this size may take around a dot, best first. */
function* spotsAround({ x, y }, { width, height }, { above, fromDot, beside }) {
  if (beside) yield { x: x + DISTANCES[0], y: y - height / 2, width, height };
  const middle = x - width / 2, onward = x - OVERHANG, back = x - width + OVERHANG;
  // A tag that runs on from its dot tries every distance so before it tries any other way, or
  // its neighbors in a row couldn't step over it.
  for (const lefts of fromDot ? [[onward], [middle, back]] : [[middle, onward, back]]) {
    for (const distance of DISTANCES) {
      const vertical = above ? [y - distance - height, y + distance] : [y + distance, y - distance - height];
      for (const top of vertical) {
        for (const left of lefts) yield { x: left, y: top, width, height };
      }
      yield { x: x + distance, y: y - height / 2, width, height };
      yield { x: x - distance - width, y: y - height / 2, width, height };
    }
  }
}

/**
 * The first spot around the part's dot that is free for a tag of one of `sizes`, taken in turn,
 * and whose leader crosses none of the `barred` rectangles.
 */
function spotFor(part, sizes, bounds, { keep, dots, stands, placed }, barred) {
  for (const [size, dimensions] of sizes.entries()) {
    if (!dimensions) continue;
    for (const spot of spotsAround(part.dot, dimensions, part)) {
      const box = fitted(spot, bounds);
      if (!box) break;
      // The leader reaches the tag's nearest point.
      const end = { x: clamp(part.dot.x, box.x, box.x + box.width), y: clamp(part.dot.y, box.y, box.y + box.height) };
      const free = !keep.some(kept => overlaps(box, kept))
        && !barred.some(kept => crosses(part.dot, end, kept))
        && !dots.some(dot => near(box, dot))
        && !stands.some(stand => overlaps(box, stand))
        && !placed.some(other => overlaps(box, other.box) || crosses(part.dot, end, other.box) || crosses(other.dot, other.end, box));
      if (free) return { box, size, end };
    }
  }
  return null;
}

/** Where a part's ring stands when there is nowhere else: on its dot, or just over it. */
function standOf({ dot, above, ring }, bounds) {
  return fitted({ x: dot.x - ring.width / 2, y: dot.y - (above ? ring.height : ring.height / 2), ...ring }, bounds);
}

/** A label in its lane, where it stays whatever else is on the screen. */
function inLane({ dot, lane, sizes }, bounds) {
  const size = sizes.length - 1, { width, height } = sizes[size], { row, back = width / 2 } = lane;
  const box = fitted({ x: dot.x - back, y: dot.y - FIRST_LANE - height - row * (height + LANE_GAP), width, height }, bounds);
  return box && { box, size, end: { x: clamp(dot.x, box.x, box.x + width), y: box.y + height } };
}

/**
 * A part's best spot: a label whose leader keeps off the kept rectangles, then one that has to
 * cross them, then the ring, and at the last the ring by its own dot, where `taken.stands` has
 * places for that. The leader may always leave a rectangle its own dot is on.
 */
function bestSpot(part, bounds, taken, text) {
  if (part.lane) return inLane(part, bounds);
  if (!part.sizes.some(Boolean)) return { box: standOf(part, bounds), size: part.sizes.length, end: part.dot };
  const inTheWay = taken.keep.filter(kept => !near(kept, part.dot));
  const offText = text.length ? spotFor(part, part.sizes, bounds, { ...taken, keep: [...taken.keep, ...text] }, inTheWay) : null;
  const label = offText ?? spotFor(part, part.sizes, bounds, taken, inTheWay) ?? spotFor(part, part.sizes, bounds, taken, []);
  if (label || !part.ring) return label;
  const size = part.sizes.length;
  const ring = spotFor(part, [part.ring], bounds, taken, []);
  if (ring) return { ...ring, size };
  const stand = taken.stands.length > 0 && standOf(part, bounds);
  return stand ? { box: stand, size, end: part.dot } : null;
}

/** A spot for each part in turn, with the tags keeping off the `stands`. */
function placeInTurn(parts, bounds, keep, stands, text) {
  const taken = { keep, dots: parts.map(({ dot }) => dot), stands, placed: [] };
  return parts.map((part) => {
    const spot = bestSpot(part, bounds, taken, text);
    if (spot) taken.placed.push({ ...spot, dot: part.dot });
    return spot;
  });
}

/**
 * A spot for each part's tag, in order: earlier parts choose first. A part is
 * `{ dot: { x, y }, above, fromDot, sizes: [{ width, height }] }` with the sizes to try,
 * fullest first, whether its tag prefers to stand above the dot, and whether it prefers to run
 * on from the dot, as tags of parts in a row do to step over each other. One with `beside` tries
 * the dot's own line first. One with a `lane` takes its shortest size at a set place over its dot:
 * lane `row`, counted up from 0, starting `back` pixels before the dot, or else centered on it. A
 * size may be null, not to be tried; with no other, the part has its ring, on its dot. A part's
 * `ring`, if it has one, is the size of what stands in where no label fits. Tags stay in `bounds` and off the
 * `keep` rectangles, and their leaders cross none of those where they can help it. They keep off
 * the `text` rectangles only while there is room elsewhere. A part `isInPage` may go without a
 * tag, and takes no room from the others for a ring. Each result is
 * `{ box, size, end }`, the tag's rectangle, the index of the size it took (the ring's comes
 * after the labels') and the leader's end on it, or null where nothing fits.
 */
export function placeTags(parts, bounds, keep = [], text = []) {
  const spots = placeInTurn(parts, bounds, keep, [], text);
  if (spots.every((spot, i) => spot || parts[i].isInPage)) return spots;
  // Kept places cost labels, so they're kept only where a part would be left with nothing.
  const stands = parts.filter(part => part.ring && !part.lane && !part.isInPage).map(part => standOf(part, bounds)).filter(Boolean);
  return placeInTurn(parts, bounds, keep, stands, text);
}

/** The nearest two dots may sit: each is to be pointed at and pressed on its own. */
const DOT_SPACING = 24;
/** Fractions of a part's width to try for its dot after the one it asks for. */
const OTHER_PLACES = [0.5, 0.2, 0.8, 0.35, 0.65];

/**
 * The dot on a part's rectangle: `at` as fractions of its width and height, or further along
 * it where an earlier dot is already there. Null where the part has no room for another.
 */
export function dotOn(rect, at, taken) {
  const y = rect.y + rect.height * at[1];
  for (const across of [at[0], ...OTHER_PLACES]) {
    const x = rect.x + rect.width * across;
    if (!taken.some(dot => Math.hypot(dot.x - x, dot.y - y) < DOT_SPACING)) return { x, y };
  }
  return null;
}

/** Where a tag's card opens: under the tag, or over it where the window ends, never on it. */
export function cardSpot(tag, { width, height }, bounds) {
  const x = clamp(tag.x, bounds.x + GAP, bounds.x + bounds.width - GAP - width);
  const under = tag.y + tag.height + GAP;
  const fits = under + height <= bounds.y + bounds.height - GAP;
  return { x, y: fits ? under : Math.max(bounds.y + GAP, tag.y - GAP - height) };
}
