// The page without its script: the README and the folders' guides as one document, made from
// the text the mock's files hold. The Worker puts it in the page's HTML.
import { esc } from '../formats.js';
import { guideOf, HOME, locate, README } from './disk.js';
import { BANNER_ALT, BANNER_URL } from './facts.js';
import { renderMarkdown } from './files.js';
import { MOCK_NOTE } from './guides.js';
import { addressOf } from './places.js';

/** The address of the README, which is the top of the disk. */
const TOP = 'readme';

const unescape = (text) => text.replace(/&#(\d+);/g, (_, code) => String.fromCharCode(Number(code)));

/** What a Markdown file's links to the disk lead to, from the folder that holds it. */
function linkedFrom(disk, { path, file }) {
  if (!file.name.endsWith('.md')) return [];
  const links = [...file.content.matchAll(/(?<!!)\[[^\]]+\]\((?!https:)([^)\s]+)\)/g)];
  return links.map(([, link]) => locate(disk, path, link)).filter(Boolean);
}

/**
 * The files the document holds, each with its folder's path: the README, then every folder's
 * guide, followed by the Markdown files and whatever else a text links to.
 */
function textsOf(disk) {
  const top = { path: [HOME], file: disk[HOME].find((item) => item.name === README) };
  const folders = disk[HOME].filter((item) => item.type === 'dir');
  const inFolder = (folder, shown) => folder.children.filter(shown).map((file) => ({ path: [HOME, folder.name], file }));
  const written = [top, ...folders.flatMap((folder) => inFolder(folder, (file) => file.name.endsWith('.md')))];
  const linked = new Set(written.flatMap((text) => linkedFrom(disk, text))
    .filter((target) => target.name !== undefined).map(addressOf));
  return [top, ...folders.flatMap((folder) => {
    const guide = guideOf(folder.children);
    return inFolder(folder, (file) => file.type === 'file' &&
      (file.name.endsWith('.md') || linked.has(addressOf({ path: [HOME, folder.name], name: file.name }))))
      .sort((a, b) => (b.file === guide) - (a.file === guide));
  })];
}

const isGuide = (disk, { path, file }) => path.length > 1 &&
  guideOf(disk[HOME].find((item) => item.name === path[1]).children) === file;

/** The address a text has in the document: a guide stands for its folder. */
function idOf(disk, text) {
  if (text.path.length === 1) return TOP;
  return addressOf(isGuide(disk, text) ? { path: text.path } : { path: text.path, name: text.file.name });
}

function sectionOf(disk, text) {
  const { path, file } = text;
  const top = path.length === 1;
  const link = (label, url) => {
    if (url.startsWith('https://')) return `<a href="${url}">${label}</a>`;
    const target = locate(disk, path, unescape(url));
    if (!target) return `<u>${label}</u>`;
    const guide = guideOf(disk[HOME].find((item) => item.name === target.path[1])?.children ?? []);
    const address = target.name === undefined || target.name === guide?.name ? { path: target.path } : target;
    return `<a href="#${addressOf(address) || TOP}">${label}</a>`;
  };
  // The README's title is the page's, so a folder's text starts a level down.
  const heading = (level, html) => `<h${top ? level : level + 1}>${html}</h${top ? level : level + 1}>`;
  const body = file.name.endsWith('.md')
    ? renderMarkdown(file.content.replace(MOCK_NOTE, ''), { heading, link }).replaceAll('<img ', '<img loading="lazy" ')
    : `<pre>${esc(file.content)}</pre>`;
  const where = top ? `<img src="${BANNER_URL}" alt="${BANNER_ALT}" />` :
    `<p class="documents-path">${esc(path[1])}/${isGuide(disk, text) ? '' : esc(file.name)}</p>`;
  return `<section id="${idOf(disk, text)}">${where}\n${body}</section>`;
}

/** The document, for a fresh copy of the disk. */
export function documentHtml(disk) {
  const contents = disk[HOME].filter((item) => item.type === 'dir')
    .map(({ name }) => `<li><a href="#${addressOf({ path: [HOME, name] })}">${esc(name)}</a></li>`).join('');
  return `<header>
<p><strong>Twin Panes</strong> · Concept · <a href="/">Current site</a></p>
<p>This is a concept for the next website. With JavaScript on, it is a working mock of the app, and what follows is the text that the mock’s files hold: where that says to press a key or pick a file, it means the mock.</p>
<nav aria-label="Contents"><ul>${contents}</ul></nav>
</header>
${textsOf(disk).map((text) => sectionOf(disk, text)).join('\n')}`;
}
