// The addresses of what the concept's disk explains: each feature folder, and each file a text
// links to. An address is the fragment of the page's URL, as in /immersive/#file-work.
import { HOME } from './disk.js';

/** The address of the README, which is the top of the disk. */
export const TOP = 'readme';

const slug = (name) => name.toLowerCase().replace(/[’']/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');

/** The address of a folder, by its `path` from the top of the disk, or of the file `name` in it. */
export const addressOf = ({ path, name }) => [...path.slice(1), ...(name === undefined ? [] : [name])].map(slug).join('/');

/** Whether `disk` has the folder at `path`. */
export function hasFolder(disk, path) {
  let items = disk[HOME];
  for (const name of path.slice(1)) {
    items = items.find((item) => item.type === 'dir' && item.name === name)?.children;
    if (!items) return false;
  }
  return true;
}

/**
 * What an address names on `disk`: the folder to list, with the name to select there if it
 * names a file. Null if the disk has no such thing.
 */
export function placeAt(disk, address) {
  const parts = address.replace(/^#/, '').split('/').filter(Boolean);
  if (parts.join() === TOP) return { path: [HOME] };
  const path = [HOME];
  let items = disk[HOME];
  for (const [index, part] of parts.entries()) {
    const item = items.find((each) => slug(each.name) === part);
    if (!item) return null;
    if (item.type !== 'dir') return index === parts.length - 1 ? { path, name: item.name } : null;
    path.push(item.name);
    items = item.children;
  }
  return { path };
}
