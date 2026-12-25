// What F5 and F6 do to the mock's disk, as the app does it: a taken name is asked about.
// Names match whatever their case, as on a Mac's usual disk.

/** The item in `list` that holds `name`. */
export function itemNamed(list, name) {
  const wanted = name.toLowerCase();
  return list.find(item => item.name.toLowerCase() === wanted);
}

/** The app's Keep Both name (KeepBothName in TwinPanesCore): `name` with the next free number. */
export function keepBothName(name, isTaken) {
  // A leading dot is a hidden name, not an extension (".profile").
  const dot = name.lastIndexOf('.');
  const extension = dot > 0 && dot < name.length - 1 ? name.slice(dot) : '';
  let base = name.slice(0, name.length - extension.length);
  let number = 2n; // A name may end in more digits than a floating-point number counts.
  const counted = base.match(/^(.*) (\d+)$/);
  if (counted) [base, number] = [counted[1], BigInt(counted[2]) + 1n];
  while (isTaken(`${base} ${number}${extension}`)) number++;
  return `${base} ${number}${extension}`;
}

/** What can be done about `item` meeting `existing`, in the app's order; the first is the default. */
export function conflictChoices(item, existing) {
  // The item would land on itself: both panels show the same folder.
  if (item === existing) return ['keepBoth', 'skip', 'stop'];
  const choices = ['replace', 'skip', 'keepBoth', 'stop'];
  return item.type === 'dir' && existing.type === 'dir' ? ['merge', ...choices] : choices;
}

/**
 * Copies or moves `item` of the list `from` into the list `into`, the folder called `folder`.
 * `ask({ item, existing, folder, choices })` is asked about each taken name and resolves to
 * `{ choice, applyToAll }`; inside merged folders too. Resolves to `{ name, stopped }`, where
 * `name` is what the item is called at the destination, or null if nothing of it went there.
 */
export async function transfer(item, { from, into, folder, move, ask }) {
  /** Answers given with Apply to All, for folders (true) and everything else. */
  const remembered = new Map();
  let stopped = false;

  /** Puts the item, or a copy of it, in place of the `replaced` items at `index`. */
  function put(item, from, into, name, index = into.length, replaced = 0) {
    // A moved folder stays the same object, so an Undo from before the move still finds it.
    const placed = move ? item : structuredClone(item);
    if (move) from.splice(from.indexOf(item), 1);
    placed.name = name;
    into.splice(index, replaced, placed);
    return name;
  }

  async function place(item, from, into, folder) {
    const existing = itemNamed(into, item.name);
    if (!existing) return put(item, from, into, item.name);

    const isFolder = item.type === 'dir';
    const choices = conflictChoices(item, existing);
    let answer = remembered.get(isFolder);
    if (!answer || !choices.includes(answer.choice)) {
      answer = await ask({ item, existing, folder, choices });
      if (answer.applyToAll) remembered.set(isFolder, answer);
    }

    switch (answer.choice) {
      case 'replace':
        return put(item, from, into, item.name, into.indexOf(existing), 1);
      case 'keepBoth':
        return put(item, from, into, keepBothName(item.name, name => itemNamed(into, name)));
      case 'merge':
        for (const child of [...item.children]) {
          await place(child, item.children, existing.children, existing.name);
          if (stopped) break;
        }
        // A move takes the folder along once nothing is left in it.
        if (move && !item.children.length) from.splice(from.indexOf(item), 1);
        return existing.name;
      case 'stop':
        stopped = true;
        return null;
      default: // Skip.
        return null;
    }
  }

  const name = await place(item, from, into, folder);
  return { name, stopped };
}
