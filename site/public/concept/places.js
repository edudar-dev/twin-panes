// The addresses of what the concept's disk explains: each feature folder, and each file a text
// links to. An address is the fragment of the page's URL, as in /concept/#file-work.

const slug = (name) => name.toLowerCase().replace(/[’']/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');

/** The address of a folder, by its `path` from the top of the disk, or of the file `name` in it. */
export const addressOf = ({ path, name }) => [...path.slice(1), ...(name === undefined ? [] : [name])].map(slug).join('/');
