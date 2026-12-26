import { esc as escapeHtml, inspector, PRETTY } from '../formats.js';
import { emptyFile, guideOf, GUIDE, HOME, locate, makeDisk, openingName, README, SECOND_FOLDER } from './disk.js';
import { BANNER_ALT, BANNER_FACTS, BANNER_URL, windowFacts } from './facts.js';
import { bytesOf, formatOf, renderMarkdown } from './files.js';
import { commandFor } from './keys.js';
import { PARTS, TAB_ORDER } from './parts.js';
import { addressOf, hasFolder, placeAt } from './places.js';
import { createDetails } from './details.js';
import { fadeOnScroll } from './fade.js';
import { createTags } from './tags.js';
import { createOverflow } from './overflow.js';
import { createPictureLayer } from './picture-layer.js';
import { cellsOnDisk, dumpHtml, recordOf } from './records.js';
import { createSourceLayer } from './source-layer.js';
import { revealOnTap } from './tap.js';
import { createTagTouch } from './tag-touch.js';
import { itemNamed, transfer } from './transfer.js';
import { createTwin } from './twin.js';
import { createWipe } from './wipe.js';
import { createXRay, optionKeyName, passFocus } from './xray.js';

(function () {
  'use strict';

  function clamp(value, min, max) {
    return value < min ? min : value > max ? max : value;
  }

  /* =======================================================================
     3. VIRTUAL FILESYSTEM & APPLICATION STATE
     ======================================================================= */
  const fsRoots = makeDisk();

  /** Gives every file the size of its bytes. */
  function measureFiles(items) {
    items.forEach((item) => {
      if (item.type === 'file') item.size = bytesOf(item).length;
      if (item.children) measureFiles(item.children);
    });
  }
  Object.values(fsRoots).forEach(measureFiles);

  const state = {
    leftPath: [HOME],
    leftSelected: README,
    rightPath: [HOME, SECOND_FOLDER],
    rightSelected: GUIDE,
    rightMode: 'preview', // 'preview' | 'hex' | 'edit' | 'dual'
    activePane: 'left',   // 'left' | 'right'
    editSidePreview: true,
    textMode: 'preview', // the view of a file that Text goes back to from Hex
    hexCursor: 0,
    splitPct: 50,
    promptMode: null
  };

  /* =======================================================================
     4. DOM REFERENCES & INSTANTIATION OF X-RAY
     ======================================================================= */
  const rootEl = document.documentElement;
  const bodyEl = document.body;
  const workspace = document.getElementById('workspace');
  const leftPane = document.getElementById('left-pane');
  const rightPane = document.getElementById('right-pane');
  const divider = document.getElementById('divider');

  const leftBreadcrumbs = document.getElementById('left-breadcrumbs');
  const leftFocusPill = document.getElementById('left-focus-pill');
  const leftTbody = document.getElementById('left-tbody');
  const leftFooterLeft = document.getElementById('left-footer-left');

  const rightHeader = document.getElementById('right-header');
  const rightBody = document.getElementById('right-body');
  const windowFactsLine = document.getElementById('xray-window-facts');
  const xrayLight = document.querySelector('.xray-light');

  const modeBtns = document.querySelectorAll('[data-mode]');
  const mobTabFiles = document.getElementById('mob-tab-files');
  const mobTabRight = document.getElementById('mob-tab-right');
  const mobTabs = { files: mobTabFiles, right: mobTabRight };

  const xrayToggleBtn = document.getElementById('xray-toggle');
  const xrayFab = document.getElementById('xray-fab');
  const xrayStatus = document.getElementById('xray-status');

  const installModal = document.getElementById('install-modal');
  const promptModal = document.getElementById('prompt-modal');
  const promptTitle = document.getElementById('prompt-title');
  const promptHint = document.getElementById('prompt-hint');
  const promptInput = document.getElementById('prompt-input');
  const promptSubmit = document.getElementById('prompt-submit');
  const promptForm = document.getElementById('prompt-form');
  const toastContainer = document.getElementById('toast-container');
  const announcer = document.getElementById('announce');
  const conflictModal = document.getElementById('conflict-modal');
  const conflictAll = document.getElementById('conflict-all');
  const conflictChoices = document.getElementById('conflict-choices');
  const themePanel = document.getElementById('theme-panel');

  // The page is written with the Mac's symbol; elsewhere the key is Alt.
  const OPTION_KEY = optionKeyName(navigator.platform);
  document.querySelectorAll('.option-key').forEach((el) => { el.textContent = OPTION_KEY; });
  xrayToggleBtn.title = `Lock X-ray (or double-tap ${OPTION_KEY})`;

  const tagsLayer = document.getElementById('xray-tags');
  const shell = document.querySelector('.app-shell');
  const wipeLayer = document.getElementById('xray-wipe');
  const wipeGrip = document.getElementById('xray-wipe-grip');
  const twin = createTwin(wipeLayer);
  const tags = createTags(tagsLayer, PARTS, {
    order: TAB_ORDER,
    onDrawn() {
      details.update();
      if (wipe.showing()) twin.draw(tagsLayer);
    }
  });
  const isXRayOn = () => rootEl.dataset.xray !== 'off';
  const details = createDetails(tagsLayer, tags, isXRayOn);
  const isXRaySeen = () => isXRayOn() || wipe.showing();
  const sourceLayer = createSourceLayer(isXRaySeen);
  const pictureLayer = createPictureLayer(isXRaySeen);
  /** The page's source and pictures drawn from their bytes, for the page as it is now. */
  function refreshLayers() {
    sourceLayer.refresh();
    pictureLayer.refresh();
    overflow.refresh();
  }
  const overflow = createOverflow(document.getElementById('xray-overflow'), {
    isNeeded: isXRayOn,
    contents: () => ({ left: listOverflow('left'), right: state.rightMode === 'dual' ? listOverflow('right') : fileOverflow() })
  });
  const tagTouch = createTagTouch({ layer: tagsLayer, tagAt: (x, y) => (isXRayOn() ? tags.at(x, y) : null) });
  /** The tags and the open card's link that Tab can reach. */
  const tagStops = () => (isXRayOn() ? Array.from(tagsLayer.querySelectorAll('button, a')).filter((el) => el.getClientRects().length) : []);

  const xray = createXRay({
    onChange(xrayState) {
      const locked = xrayState === 'locked';
      const turned = locked !== (rootEl.dataset.xray === 'locked');
      // A peek comes and goes unannounced.
      if (turned) xrayStatus.textContent = locked ? 'X-ray locked' : 'X-ray unlocked';
      rootEl.dataset.xray = xrayState;
      if (turned) wipe.follow(locked);
      passFocus(document.activeElement, xrayState !== 'off');
      xrayToggleBtn.setAttribute('aria-pressed', String(locked));
      xrayFab.setAttribute('aria-pressed', String(locked));
      if (xrayState !== 'off') {
        refreshLayers();
        return tags.redraw();
      }
      details.close();
      // A hidden tag, card or link of the source would drop the focus to the page.
      const focused = document.activeElement;
      if (tagsLayer.contains(focused) || focused?.closest('.source-layer')) focusPane(paneInSight());
    },
    onLinkClick() {
      // Not for screen readers, which hear only of locking and unlocking.
      popToast(`Double-tap ${OPTION_KEY} to lock X-ray.`).setAttribute('aria-hidden', 'true');
    }
  });

  const wipe = createWipe({
    root: rootEl,
    twin,
    // All that X-ray is seen on: the window, the paper over it and the tags.
    sources: [shell, document.getElementById('xray-layer'), tagsLayer],
    width: () => window.innerWidth,
    // A phone has one control for X-ray: its button is the handle too.
    grip: () => (isNarrow() ? xrayFab : wipeGrip).getBoundingClientRect(),
    isButton: () => isNarrow(),
    isLocked: () => rootEl.dataset.xray === 'locked',
    toggleLock: () => xray.toggle(),
    onShow() {
      refreshLayers();
      tags.redraw();
    }
  });

  /* =======================================================================
     5. WHAT X-RAY SAYS ABOUT THE WINDOW
     ======================================================================= */
  function showWindowFacts() {
    windowFactsLine.textContent = windowFacts(window.innerWidth, window.innerHeight, window.devicePixelRatio);
  }

  /* =======================================================================
     6. FILESYSTEM & FORMATTING HELPERS
     ======================================================================= */
  /** A folder's items in the order a list shows them: folders first, then files, each by name. */
  const listed = items => items.slice().sort((a, b) => (b.type === 'dir') - (a.type === 'dir') || a.name.localeCompare(b.name));

  /** The item now on `row` of the list, or the last one if the list has become shorter. */
  const itemOnRow = (items, row) => listed(items)[Math.min(row, items.length - 1)];

  function getDirItems(pathArr) {
    let items = fsRoots[pathArr[0]] || [];
    for (let i = 1; i < pathArr.length; i++) {
      const dir = items.find((x) => x.name === pathArr[i] && x.type === 'dir');
      if (!dir) return [];
      items = dir.children;
    }
    return items;
  }

  const PARENT_ROW = { name: '..', type: 'dir', kind: 'Parent', perms: 'drwxr-xr-x', uti: 'public.folder', size: 0, modified: '—' };

  function getSelectedItem(side) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    const items = getDirItems(pathArr);
    if (selName === '..') return { ...PARENT_ROW, children: getDirItems(pathArr.slice(0, -1)) };
    return items.find((x) => x.name === selName) || listed(items)[0] || null;
  }

  /** What the preview shows: the item at the cursor, or for a folder there, its guide. */
  function previewedItem() {
    const item = getSelectedItem('left');
    if (item?.type !== 'dir') return item;
    return guideOf(item.name === '..' ? getDirItems(state.leftPath) : item.children) ?? item;
  }

  /** What the rows of a list have no room for. */
  function listOverflow(side) {
    const list = listOf(side), items = getDirItems(side === 'left' ? state.leftPath : state.rightPath);
    const pieces = Array.from(list?.children ?? []).flatMap((row) => {
      const item = items.find(({ name }) => name === row.dataset.name);
      return item ? [{ from: row, html: () => `${cellsOnDisk(item)[0]}\n<i>${escapeHtml(recordOf(item))}</i>` }] : [];
    });
    return { view: list?.closest('.file-list-wrap'), pieces };
  }

  /** The bytes of what the right panel shows: a page's block by block, another file's from where Hex stops. */
  function fileOverflow() {
    const dumped = (from, bytes, offset) => (bytes.length ? [{ from, html: (room) => dumpHtml(bytes, offset, room) }] : []);
    const page = document.getElementById('preview-scroll'), blocks = sourceLayer.blocks();
    if (page && blocks.length) {
      return { view: page, pieces: [...blocks, ...pictureLayer.unshown()].flatMap(({ element, bytes, offset }) => dumped(element, bytes, offset)) };
    }
    const file = state.rightMode === 'preview' ? previewedItem() : getSelectedItem('left');
    if (file?.type !== 'file') return { view: rightBody, pieces: [] };
    const offset = rightBody.querySelector('.hex-bytes') ? HEX_SHOWN_BYTES : 0;
    return { view: rightBody, pieces: dumped(rightBody, bytesOf(file).subarray(offset), offset) };
  }

  function formatSize(bytes, type) {
    if (type === 'dir') return '—';
    if (bytes < 1024) return bytes + ' B';
    if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
    if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    return (bytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB';
  }

  function getFileIconSvg(item) {
    if (item.name === '..') return '<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="var(--dim)" stroke-width="2"><path d="M15 18l-6-6 6-6"/></svg>';
    if (item.type === 'dir') return '<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="var(--tint-dim)" stroke="var(--tint)" stroke-width="1.8"><path d="M3 7a2 2 0 012-2h4l2 2h8a2 2 0 012 2v8a2 2 0 01-2 2H5a2 2 0 01-2-2V7z"/></svg>';
    if (item.type === 'app') return '<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="var(--accent-dim)" stroke="var(--accent)" stroke-width="1.8"><rect x="3" y="3" width="18" height="18" rx="4"/><line x1="12" y1="3" x2="12" y2="21"/></svg>';
    if (item.name.endsWith('.swift')) return '<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="1.8"><path d="M16 18l6-6-6-6M8 6l-6 6 6 6"/></svg>';
    return '<svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="var(--dim)" stroke-width="1.8"><path d="M14 2H6a2 2 0 00-2 2v16a2 2 0 002 2h12a2 2 0 002-2V8z"/><polyline points="14 2 14 8 20 8"/></svg>';
  }

  /* =======================================================================
     7. BANNER
     ======================================================================= */
  // In X-ray the artwork dims behind a drawing of it, cropped as it is.
  const BANNER_HTML =
    `<div class="banner-frame">` +
    `<img class="banner-img" src="${BANNER_URL}" alt="${BANNER_ALT}" />` +
    `<img class="banner-img banner-blueprint swap-xray" src="/concept/banner-blueprint.svg" alt="" />` +
    `<span class="xray-facts swap-xray">${BANNER_FACTS}</span>` +
    `</div>`;

  /* =======================================================================
     8. DIRECTORY TABLE & RIGHT PANE RENDERERS
     ======================================================================= */
  function renderFileList(side, crumbsEl, tbodyEl, footerLeftEl) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    const items = getDirItems(pathArr);

    crumbsEl.innerHTML = '';
    pathArr.forEach((seg, idx) => {
      if (idx > 0) {
        const sep = document.createElement('span');
        sep.className = 'crumb-sep';
        sep.textContent = '/';
        crumbsEl.appendChild(sep);
      }
      const btn = document.createElement('button');
      btn.className = 'crumb' + (idx === pathArr.length - 1 ? ' current' : '');
      btn.textContent = seg;
      btn.addEventListener('click', () => {
        setActivePane(side);
        openFolder(side, pathArr.slice(0, idx + 1));
      });
      crumbsEl.appendChild(btn);
    });
    // Where the path is longer than the header, as on a phone, the folder listed is what shows.
    crumbsEl.scrollLeft = crumbsEl.scrollWidth;

    const rows = [];
    if (pathArr.length > 1) {
      rows.push(PARENT_ROW);
    }
    rows.push(...listed(items));

    const held = tbodyEl.contains(document.activeElement);
    tbodyEl.closest('table').setAttribute('aria-label', `${side === 'left' ? 'Left' : 'Right'} panel: ${pathArr.join('/')}`);
    tbodyEl.innerHTML = '';
    rows.forEach((item) => {
      const tr = document.createElement('tr');
      tr.className = 'file-row' + (item.name === selName ? ' selected' : '');
      tr.dataset.name = item.name;
      tr.setAttribute('aria-selected', String(item.name === selName));
      // One row of the list is Tab's stop, and the arrows move it.
      tr.tabIndex = item.name === selName ? 0 : -1;

      const nameClass = item.type === 'dir' ? 'col-name is-dir' : 'col-name';
      const displayName = item.type === 'dir' && item.name !== '..' ? item.name + '/' : item.name;

      // X-ray shows what a cell is on disk in its place.
      const onDisk = cellsOnDisk(item).map((html) => (html && item.name !== '..' ? `<span class="on-disk" aria-hidden="true">${html}</span>` : ''));
      tr.innerHTML =
        `<td><div class="${nameClass}">${getFileIconSvg(item)}<span>${escapeHtml(displayName)}</span></div>${onDisk[0]}</td>` +
        `<td class="col-kind">${escapeHtml(item.kind || 'File')}${onDisk[1]}</td>` +
        `<td class="col-size">${formatSize(item.size || 0, item.type)}${onDisk[2]}</td>`;

      tr.addEventListener('click', () => {
        setActivePane(side);
        if (side === 'left') state.leftSelected = item.name;
        else state.rightSelected = item.name;
        state.hexCursor = 0;
        // On a phone one tap opens a folder.
        if (isNarrow() && item.type === 'dir') {
          activateSelectedRow(side);
          return;
        }
        renderAll();
      });

      tr.addEventListener('dblclick', () => {
        if (isNarrow() && item.type === 'dir') return;
        setActivePane(side);
        if (side === 'left') state.leftSelected = item.name;
        else state.rightSelected = item.name;
        activateSelectedRow(side);
      });

      tbodyEl.appendChild(tr);
    });
    if (held) tbodyEl.querySelector('tr.selected')?.focus();

    if (footerLeftEl) {
      const sel = getSelectedItem(side);
      const selInfo = sel ? ` · ${sel.name} (${formatSize(sel.size || 0, sel.type)})` : '';
      footerLeftEl.textContent = `${items.length} ${items.length === 1 ? 'item' : 'items'}${selInfo}`;
    }
  }

  /** Lists a folder with its guide selected, so that the other panel explains it. */
  function openFolder(side, path) {
    const name = openingName(listed(getDirItems(path))) ?? (path.length > 1 ? '..' : null);
    if (side === 'left') {
      state.leftPath = path;
      state.leftSelected = name;
    } else {
      state.rightPath = path;
      state.rightSelected = name;
    }
    state.hexCursor = 0;
    // A guide is read in the preview, not as bytes or in the editor.
    if (side === 'left' && (state.rightMode === 'hex' || state.rightMode === 'edit')) markRightMode('preview');
    renderAll();
  }

  function openParent(side) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    if (pathArr.length > 1) openFolder(side, pathArr.slice(0, -1));
  }

  function activateSelectedRow(side) {
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    if (selName === '..') {
      openParent(side);
      return;
    }
    const item = getSelectedItem(side);
    if (!item) return;
    // A phone shows one panel at a time, so opening from its list goes on to the other one.
    openingFromList(side, selName, () => {
      if (item.type === 'dir') {
        openFolder(side, [...pathArr, item.name]);
        // Go to the guide.
        if (isNarrow() && side === 'left') showMobileTab('right');
      } else if (side === 'right') {
        showSecondPanelFile();
      } else {
        if (state.rightMode === 'dual') setRightMode('preview');
        if (isNarrow()) showMobileTab('right');
      }
    });
  }

  /**
   * Runs `open`, which goes on from a panel's list. Where that takes a phone from the file list
   * to the other panel, Back returns to the list, with `name` selected.
   */
  function openingFromList(side, name, open) {
    const fromList = side === 'left' && isNarrow() && paneInSight() === 'left';
    if (fromList) {
      // A tap on a folder gets here before the row it picked is drawn.
      drawn = { path: state.leftPath, name };
      noteInEntry({ ...drawn, list: true });
    }
    open();
    // Back undoes that step too. A folder of the top one has its entry by now; a file, or a
    // folder further in, gets one here.
    if (fromList && history.state.list) history.pushState({ path: state.leftPath, name: state.leftSelected }, '');
  }

  /**
   * The second panel only lists files, so what it opens is shown from the left panel, which goes
   * there: never the file the left one had selected.
   */
  function showSecondPanelFile() {
    showOnDisk({ path: state.rightPath, name: state.rightSelected });
  }

  /** Gives each disk link the address of what it names, from the folder of the file that holds it. */
  function addressLinks(view, folder) {
    view.querySelectorAll('a[data-disk-path]').forEach((link) => {
      const target = locate(fsRoots, folder, link.dataset.diskPath);
      if (target) link.href = '#' + addressOf(target);
    });
  }

  /** Makes a rendered Markdown file's disk links open what they name, from the file's folder. */
  function wireDiskLinks(view, folder) {
    addressLinks(view, folder);
    view.addEventListener('click', (e) => {
      const link = e.target.closest('a[data-disk-path]');
      // A new tab or window opens the address, as for any link.
      if (!link || e.metaKey || e.ctrlKey || e.shiftKey) return;
      e.preventDefault();
      const target = locate(fsRoots, folder, link.dataset.diskPath);
      if (target) showOnDisk(target);
      else showToast(`“${link.textContent}” isn’t where this link expects it.`);
    });
  }

  /** Lists a folder in the left panel, or selects a file there, and shows it in the right one. */
  function showOnDisk({ path, name }) {
    focusPane('left');
    if (name === undefined) {
      openFolder('left', path);
    } else {
      state.leftPath = path;
      state.leftSelected = name;
      state.hexCursor = 0;
      markRightMode('preview');
      renderAll();
    }
    if (isNarrow()) showMobileTab('right');
  }

  // One alternative per color, tried together so that no match lands inside another's markup.
  const TOKENS = /(?<com>\/\/.*$)|(?<str>"(?:[^"\\\n]|\\.)*")|\b(?:(?<kw>import|public|private|final|class|enum|struct|func|let|var|return|static|true|false|nil)|(?<type>NSView|NSButton|Command|CommandDispatcher|FunctionKeyBar|LargeTextLimits|VirtualTextView|VirtualTextViewport)|(?<num>\d+(?:[._]\d+)*))\b/gm;

  function highlightCode(src) {
    let html = '', end = 0;
    for (const match of src.matchAll(TOKENS)) {
      const [kind] = Object.entries(match.groups).find(([, text]) => text !== undefined);
      html += `${escapeHtml(src.slice(end, match.index))}<span class="tok-${kind}">${escapeHtml(match[0])}</span>`;
      end = match.index + match[0].length;
    }
    return html + escapeHtml(src.slice(end));
  }

  function getBytesForItem(item) {
    if (!item) return new Uint8Array([0]);
    if (item.type === 'app') {
      const hdr = [0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00];
      const txt = `MOCK BYTES :: ${item.name}`;
      const out = new Uint8Array(hdr.length + txt.length);
      out.set(hdr, 0);
      for (let i = 0; i < txt.length; i++) out[hdr.length + i] = txt.charCodeAt(i);
      return out;
    }
    return item.type === 'dir' ? bytesOf({ content: item.name }) : bytesOf(item);
  }

  /** Moves the hex view's cursor by a key, while there is a hex view; says whether it took the key. */
  let hexKeys = null;

  /** The mock draws every byte it shows, so it shows only the start of a long file. */
  const HEX_SHOWN_BYTES = 1024;
  const offsetHex = (offset, width) => offset.toString(16).padStart(width, '0').toUpperCase();

  function hexStatus(bytes) {
    const shown = bytes.length > HEX_SHOWN_BYTES
      ? ` · First ${HEX_SHOWN_BYTES.toLocaleString('en-US')} of ${bytes.length.toLocaleString('en-US')} bytes` : '';
    return `Offset 0x${offsetHex(state.hexCursor, 1)} (${state.hexCursor}) · Read-only${shown}`;
  }

  /** The width that sixteen bytes to a row take, with offsets, characters and the scrollbar. */
  const WIDE_HEX_PX = 640;
  /** Sixteen, as in the app unless set otherwise, or eight where the panel is too narrow. */
  const bytesPerRow = () => (rightBody.clientWidth < WIDE_HEX_PX ? 8 : 16);

  // The rows follow the panel's width, as the window or the divider changes it.
  new ResizeObserver(() => {
    const grid = document.getElementById('hex-grid');
    if (grid && Number(grid.dataset.perRow) !== bytesPerRow()) redrawHexRows(grid);
  }).observe(rightBody);

  /** Draws the rows again for the panel's width, keeping the place in the file and the keyboard. */
  function redrawHexRows(grid) {
    const held = grid.contains(document.activeElement);
    // The rows are all one height, so the share of the height scrolled past is that of the bytes.
    const passed = grid.scrollHeight ? grid.scrollTop / grid.scrollHeight : 0;
    renderRightPane();
    const drawn = document.getElementById('hex-grid');
    drawn.scrollTop = passed * drawn.scrollHeight;
    if (!held) return;
    const cell = drawn.querySelector('[role="gridcell"][aria-selected="true"]');
    cell.focus({ preventScroll: true });
    // Half as many bytes fit in view when the rows halve, which can leave this one below it.
    cell.scrollIntoView({ block: 'nearest' });
  }

  function renderHexView(item) {
    const bytes = getBytesForItem(item);
    const count = Math.min(bytes.length, HEX_SHOWN_BYTES);
    const perRow = bytesPerRow();
    if (state.hexCursor >= count) state.hexCursor = 0;

    rightHeader.innerHTML =
      `<div class="breadcrumbs"><span class="crumb current roomy-only">HexView</span><span class="crumb-sep roomy-only">·</span><span>${item ? escapeHtml(item.name) : 'None'}</span></div>` +
      `<div style="display:flex;align-items:center;gap:6px;">` +
      (state.rightMode === 'hex' && !item?.bytes ? `<button class="btn-secondary" id="btn-hex-text" style="padding:2px 8px;font-size:11px;">Text<span class="roomy-only">(⌃⌘T)</span></button>` : '') +
      `<span class="focus-pill"><span class="focus-dot"></span>${state.activePane === 'right' ? 'ACTIVE' : 'TARGET'}</span>` +
      `</div>`;
    document.getElementById('btn-hex-text')?.addEventListener('click', () => setRightMode(state.textMode));

    let rowsHtml = '';
    for (let off = 0; off < count; off += perRow) {
      let hexCells = '', asciiCells = '';
      for (let c = 0; c < perRow; c++) {
        const idx = off + c;
        if (idx < count) {
          const b = bytes[idx];
          const selCls = idx === state.hexCursor ? ' sel' : '';
          const gapCls = c === perRow / 2 - 1 ? ' gap' : '';
          const cursor = idx === state.hexCursor;
          hexCells += `<span class="hex-byte${selCls}${gapCls}" data-idx="${idx}" role="gridcell" aria-selected="${cursor}" tabindex="${cursor ? 0 : -1}">${offsetHex(b, 2)}</span>`;
          const ch = (b >= 32 && b <= 126) ? escapeHtml(String.fromCharCode(b)) : '·';
          asciiCells += `<span class="hex-ch${selCls}" data-idx="${idx}">${ch}</span>`;
        } else {
          hexCells += '<span class="hex-byte" style="opacity:0.15;" aria-hidden="true">  </span>';
        }
      }
      // The characters repeat the bytes, so a screen reader reads the bytes alone.
      rowsHtml += `<div class="hex-row" role="row"><span class="hex-off" role="rowheader">${offsetHex(off, 8)}</span><span class="hex-bytes">${hexCells}</span><span class="hex-ascii" aria-hidden="true">${asciiCells}</span></div>`;
    }

    rightBody.innerHTML =
      `<div class="hex-wrap">` +
      `  <div class="hex-scroll" id="hex-grid" data-per-row="${perRow}" role="grid" aria-label="Bytes of ${item ? escapeHtml(item.name) : 'nothing'}">${rowsHtml}</div>` +
      `  <div id="hex-inspector" role="region" aria-label="Data inspector" tabindex="0">${inspector({ bytes, pos: state.hexCursor })}</div>` +
      `  <div class="hex-status">${hexStatus(bytes)}</div>` +
      `</div>`;

    // Marks the byte in place, so that the view stays where it was scrolled to.
    const grid = document.getElementById('hex-grid');
    const moveCursor = (to) => {
      state.hexCursor = clamp(to, 0, count - 1);
      grid.querySelectorAll('[data-idx]').forEach((el) => el.classList.toggle('sel', Number(el.dataset.idx) === state.hexCursor));
      grid.querySelectorAll('[role="gridcell"]').forEach((el) => {
        const cursor = Number(el.dataset.idx) === state.hexCursor;
        el.setAttribute('aria-selected', String(cursor));
        el.tabIndex = cursor ? 0 : -1;
      });
      document.getElementById('hex-inspector').innerHTML = inspector({ bytes, pos: state.hexCursor });
      rightBody.querySelector('.hex-status').textContent = hexStatus(bytes);
    };
    grid.addEventListener('click', (e) => {
      const target = e.target.closest('[data-idx]');
      if (target) moveCursor(Number(target.dataset.idx));
    });
    hexKeys = (key) => {
      const step = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -perRow, ArrowDown: perRow }[key];
      // An empty file has no byte to move to.
      if (!count || (step === undefined && key !== 'Home' && key !== 'End')) return false;
      moveCursor(key === 'Home' ? 0 : key === 'End' ? count - 1 : state.hexCursor + step);
      const cell = grid.querySelector('[role="gridcell"][aria-selected="true"]');
      cell.scrollIntoView({ block: 'nearest' });
      if (grid.contains(document.activeElement)) cell.focus();
      return true;
    };
  }

  /** The file laid out and colored, as Quick View shows it, or why it can't be. */
  function prettyHtml(text, format) {
    try {
      return PRETTY[format](text);
    } catch (_) {
      return `<i class="c">This file doesn’t parse as ${format.toUpperCase()}. Showing it as text.</i>\n\n${escapeHtml(text)}`;
    }
  }

  /** The ways in that follow the README. */
  const README_EXTRAS_HTML =
    `  <div class="hero-cta-strip">` +
    `    <button class="btn-primary" id="btn-hero-dl">Build it from source</button>` +
    `    <button class="btn-secondary" id="btn-hero-hex">Inspect Bytes (Hex)</button>` +
    `    <button class="btn-secondary" id="btn-hero-dual">Open Dual Dir</button>` +
    `  </div>`;

  /** A Markdown file as Quick View shows it: the README or a folder's guide. */
  function renderMarkdownPane(file, rightRole) {
    const item = getSelectedItem('left');
    const isReadme = file.name === README;
    // The guide of a folder at the cursor offers to open the folder instead.
    let action =
      `<button class="btn-secondary" id="btn-quick-hex" style="padding:2px 8px;font-size:11px;">Hex<span class="roomy-only">(⌃⌘H)</span></button>` +
      `<button class="btn-secondary" id="btn-quick-edit" style="padding:2px 8px;font-size:11px;">Edit<span class="roomy-only">(F4)</span></button>`;
    if (item.type === 'dir') {
      action = item.name === '..' ? '' : `<button class="btn-secondary" id="btn-enter-dir" style="padding:2px 8px;font-size:11px;">Open ${escapeHtml(item.name)}/</button>`;
    }
    rightHeader.innerHTML =
      `<div class="breadcrumbs"><span class="crumb current roomy-only">MarkdownPreviewView</span><span class="crumb-sep roomy-only">·</span><span>${escapeHtml(file.name)}</span></div>` +
      `<div style="display:flex;align-items:center;gap:6px;">` +
      `  ${action}` +
      `  <span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>` +
      `</div>`;

    rightBody.innerHTML =
      `<div class="right-scroll" id="preview-scroll" role="region" aria-label="${escapeHtml(file.name)}" tabindex="0"><div class="preview-container">` +
      (isReadme ? BANNER_HTML : '') +
      `  <article class="md-view">${renderMarkdown(file.content)}</article>` +
      (isReadme ? README_EXTRAS_HTML : '') +
      `</div></div>`;
    sourceLayer.show(file.content);
    pictureLayer.refresh();
    revealOnTap(rightBody.querySelector('.preview-container'), isXRayOn);

    // A folder at the cursor is shown by its guide, whose links start inside it.
    const folder = item.type === 'dir' && item.name !== '..' ? [...state.leftPath, item.name] : state.leftPath;
    wireDiskLinks(rightBody.querySelector('article'), folder);
    document.getElementById('btn-quick-hex')?.addEventListener('click', () => setRightMode('hex'));
    document.getElementById('btn-quick-edit')?.addEventListener('click', () => setRightMode('edit'));
    document.getElementById('btn-enter-dir')?.addEventListener('click', () => activateSelectedRow('left'));
    if (isReadme) {
      document.getElementById('btn-hero-dl').addEventListener('click', openInstallModal);
      document.getElementById('btn-hero-hex').addEventListener('click', () => setRightMode('hex'));
      document.getElementById('btn-hero-dual').addEventListener('click', () => setRightMode('dual'));
    }
  }

  let editorWidthObserver = new ResizeObserver(() => {});

  /** Draws with `draw`, and if that took away what had the keyboard, gives it to the panel again. */
  function keepingFocus(draw) {
    const side = leftPane.contains(document.activeElement) ? 'left' : rightPane.contains(document.activeElement) ? 'right' : null;
    draw();
    if (side && (document.activeElement === bodyEl || !document.activeElement)) focusPane(side);
  }

  function renderRightPane() {
    keepingFocus(drawRightPane);
  }

  function drawRightPane() {
    hexKeys = null;
    editorWidthObserver.disconnect();
    const item = getSelectedItem('left');
    const rightRole = state.activePane === 'right' ? 'ACTIVE' : 'TARGET';

    if (state.rightMode === 'dual') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs" id="right-breadcrumbs"></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;
      rightBody.innerHTML =
        `<div class="file-list-wrap">` +
        `  <table class="file-table" role="grid">` +
        `    <thead><tr><th>Name</th><th class="col-kind">Kind</th><th class="col-size" style="text-align:right;">Size</th></tr></thead>` +
        `    <tbody id="right-tbody"></tbody>` +
        `  </table>` +
        `</div>` +
        `<div class="pane-footer"><span id="right-footer-left">0 items</span><span>F5 Copy · F6 Move</span></div>`;
      renderFileList('right', document.getElementById('right-breadcrumbs'), document.getElementById('right-tbody'), document.getElementById('right-footer-left'));
      return;
    }

    if (state.rightMode === 'hex') {
      renderHexView(item);
      return;
    }

    if (state.rightMode === 'edit') {
      // Binary files open in Hex, as in the app.
      if (item && item.bytes) {
        renderHexView(item);
        return;
      }
      const isEditable = item && item.type === 'file';
      const isMd = isEditable && item.name.endsWith('.md');

      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current roomy-only">TextEditKit</span><span class="crumb-sep roomy-only">·</span><span>${item ? escapeHtml(item.name) : 'No file'}</span></div>` +
        `<div style="display:flex;align-items:center;gap:6px;">` +
        (isMd ? `<button class="btn-secondary" id="btn-toggle-live-md" style="padding:2px 8px;font-size:11px;">${state.editSidePreview ? 'Hide' : 'Show'} Split Preview</button>` : '') +
        `<button class="btn-secondary" id="btn-back-preview" style="padding:2px 8px;font-size:11px;">Done</button>` +
        `</div>`;

      if (!isEditable) {
        rightBody.innerHTML =
          `<div style="padding:36px;color:var(--text-muted);text-align:center;">` +
          `  <p style="margin-bottom:10px;">Select a Markdown, Swift, JSON, or text file in the left panel to edit in <strong>TextEditKit</strong>.</p>` +
          `  <button class="btn-secondary" id="btn-edit-readme">Edit ${README}</button>` +
          `</div>`;
        const eb = document.getElementById('btn-edit-readme');
        if (eb) eb.addEventListener('click', () => {
          state.leftPath = [HOME];
          state.leftSelected = README;
          renderAll();
        });
      } else {
        rightBody.innerHTML =
          `<div class="editor-wrap"><div class="editor-split">` +
          `  <div class="editor-pane">` +
          `    <div class="editor-gutter" id="edit-gutter" aria-hidden="true"></div>` +
          `    <div class="editor-measure" id="edit-measure" aria-hidden="true"></div>` +
          `    <textarea class="editor-textarea" id="edit-textarea" spellcheck="false" aria-label="Editing ${escapeHtml(item.name)}"></textarea>` +
          `  </div>` +
          (isMd && state.editSidePreview ? `<div class="editor-live-preview md-view" id="edit-live-md" role="region" aria-label="Preview" tabindex="0"></div>` : '') +
          `</div></div>`;

        const ta = document.getElementById('edit-textarea');
        const gutter = document.getElementById('edit-gutter');
        const liveMd = document.getElementById('edit-live-md');
        ta.value = item.content || '';

        const measure = document.getElementById('edit-measure');
        const numberLines = () => {
          measure.style.width = ta.clientWidth + 'px';
          measure.replaceChildren(...ta.value.split('\n').map((line) => {
            const block = document.createElement('div');
            block.textContent = line || ' ';
            return block;
          }));
          const heights = Array.from(measure.children, (block) => block.getBoundingClientRect().height);
          gutter.replaceChildren(...heights.map((height, index) => {
            const number = document.createElement('div');
            number.style.height = height + 'px';
            number.textContent = index + 1;
            return number;
          }));
          gutter.scrollTop = ta.scrollTop;
        };

        const syncEditor = () => {
          item.content = ta.value;
          item.size = bytesOf(item).length;
          item.modified = 'Just now';
          numberLines();
          if (liveMd) {
            liveMd.innerHTML = renderMarkdown(ta.value);
            addressLinks(liveMd, state.leftPath);
          }
          renderFileList('left', leftBreadcrumbs, leftTbody, leftFooterLeft);
        };
        if (liveMd) {
          liveMd.innerHTML = renderMarkdown(ta.value);
          wireDiskLinks(liveMd, state.leftPath);
        }
        // Runs once on start, and again whenever the divider or the window changes the wrapping.
        editorWidthObserver.disconnect();
        editorWidthObserver = new ResizeObserver(numberLines);
        editorWidthObserver.observe(ta);
        ta.addEventListener('input', syncEditor);
        ta.addEventListener('scroll', () => { gutter.scrollTop = ta.scrollTop; });
        ta.addEventListener('focus', () => setActivePane('right'));
      }

      const bp = document.getElementById('btn-back-preview');
      if (bp) bp.addEventListener('click', () => setRightMode('preview'));
      const tm = document.getElementById('btn-toggle-live-md');
      if (tm) tm.addEventListener('click', () => { state.editSidePreview = !state.editSidePreview; renderRightPane(); });
      return;
    }

    // PREVIEW MODE (F3)
    const shown = previewedItem();
    if (shown?.type === 'file' && shown.name.endsWith('.md')) {
      renderMarkdownPane(shown, rightRole);
      return;
    }

    if (!item || item.type === 'dir') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">Quick View</span><span class="crumb-sep">·</span><span>${item ? escapeHtml(item.name) + '/' : ''}</span></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;
      const cnt = item && item.children ? item.children.length : 0;
      rightBody.innerHTML =
        `<div class="right-scroll"><div class="preview-container">` +
        `  <div class="card">` +
        `    <div class="card-eyebrow"><span>DIRECTORY</span><span>${item ? item.perms : ''}</span></div>` +
        `    <h2 style="font-size:18px;margin-bottom:6px;">${item ? escapeHtml(item.name) + '/' : ''}</h2>` +
        `    <p style="color:var(--text-muted);margin-bottom:14px;">Contains ${cnt} items. Press Enter or double-click to open.</p>` +
        `    <button class="btn-primary" id="btn-enter-dir">Open ${item ? escapeHtml(item.name) + '/' : ''}</button>` +
        `  </div>` +
        `</div></div>`;
      const ed = document.getElementById('btn-enter-dir');
      if (ed) ed.addEventListener('click', () => activateSelectedRow('left'));
      return;
    }

    if (item.type === 'app') {
      rightHeader.innerHTML =
        `<div class="breadcrumbs"><span class="crumb current">Application</span><span class="crumb-sep">·</span><span>${escapeHtml(item.name)}</span></div>` +
        `<span class="focus-pill"><span class="focus-dot"></span>${rightRole}</span>`;

      rightBody.innerHTML =
        `<div class="right-scroll"><div class="preview-container">` +
        `  <div class="card" style="display:flex;flex-direction:column;gap:14px;">` +
        `    <div class="card-eyebrow"><span>APPLE SILICON · MACOS 15 OR LATER</span><span>${formatSize(item.size, item.type)}</span></div>` +
        `    <h2 style="font-size:20px;color:var(--text-primary);">${escapeHtml(item.name)}</h2>` +
        `    <p style="color:var(--text-muted);">${escapeHtml(item.content)}</p>` +
        `    <div style="display:flex;flex-wrap:wrap;gap:8px;">` +
        `      <button class="btn-primary" id="btn-rel-dl">Build it from source</button>` +
        `      <button class="btn-secondary" id="btn-rel-hex">Inspect Bytes (Hex)</button>` +
        `    </div>` +
        `  </div>` +
        `</div></div>`;

      document.getElementById('btn-rel-hex').addEventListener('click', () => setRightMode('hex'));
      document.getElementById('btn-rel-dl').addEventListener('click', openInstallModal);
      return;
    }

    if (item.bytes) {
      renderHexView(item);
      return;
    }

    // Structured files are laid out, as in Quick View; other text shows as it is.
    const format = formatOf(item.name);
    const lines = (item.content || '').split('\n');
    const gutterNums = lines.map((_, idx) => idx + 1).join('\n');
    rightHeader.innerHTML =
      `<div class="breadcrumbs"><span class="crumb current roomy-only">${format ? 'Quick View' : 'VirtualTextView'}</span><span class="crumb-sep roomy-only">·</span><span>${escapeHtml(item.name)}</span></div>` +
      `<div style="display:flex;align-items:center;gap:6px;">` +
      `  <button class="btn-secondary" id="btn-code-hex" style="padding:2px 8px;font-size:11px;">Hex<span class="roomy-only">(⌃⌘H)</span></button>` +
      `  <button class="btn-secondary" id="btn-code-edit" style="padding:2px 8px;font-size:11px;">Edit<span class="roomy-only">(F4)</span></button>` +
      `</div>`;

    rightBody.innerHTML =
      `<div class="right-scroll"><div class="preview-container">` +
      `  <div class="code-viewer">` +
      `    <div class="code-viewer-bar"><span>${escapeHtml(item.uti)} · ${format ? 'Pretty' : `${lines.length} lines`} · ${formatSize(item.size, 'file')}</span><span style="color:var(--tint-ink);">${item.encoding ?? 'UTF-8'} · LF</span></div>` +
      `    <div class="code-lines" role="region" aria-label="Contents of ${escapeHtml(item.name)}" tabindex="0">${format
        ? `<div class="code-body">${prettyHtml(item.content, format)}</div>`
        : `<div class="code-gutter">${gutterNums}</div><div class="code-body">${item.name.endsWith('.swift') ? highlightCode(item.content) : escapeHtml(item.content || '')}</div>`}</div>` +
      `  </div>` +
      `</div></div>`;

    document.getElementById('btn-code-hex').addEventListener('click', () => setRightMode('hex'));
    document.getElementById('btn-code-edit').addEventListener('click', () => setRightMode('edit'));
  }

  /* =======================================================================
     9. ADDRESSES AND HISTORY
     ======================================================================= */
  /** A folder's feature folder, or the top itself: what the history tells apart. */
  const featureOf = (path) => path.slice(0, 2);
  /** The feature folder that the history's current entry stands for. */
  let recorded = [HOME];
  const addressUrl = (address) => (address ? `#${address}` : location.pathname + location.search);

  /** Adds to what the history's current entry keeps, for when Back returns to it. */
  function noteInEntry(note) {
    history.replaceState({ ...history.state, ...note }, '');
  }

  /** The left panel's folder and row as last drawn. */
  let drawn;

  /** Gives each feature folder the left panel goes to an entry of its own, so that Back returns. */
  function recordPlace() {
    const left = drawn;
    drawn = { path: state.leftPath, name: state.leftSelected };
    const path = featureOf(state.leftPath);
    if (path.join('/') === recorded.join('/')) return;
    // What a phone showed last is what Back shows again, and whether that was the list.
    if (isNarrow()) noteInEntry({ ...left, list: paneInSight() === 'left' });
    recorded = path;
    // The entry keeps the path, as folders that a visitor names can share an address.
    history.pushState({ path }, '', addressUrl(addressOf({ path })));
    // The current site, if it is around this page, has the address that a visitor sees.
    window.dispatchEvent(new Event('placechange'));
  }

  /**
   * Shows the folder that the history's entry keeps, while the disk has it, or else what the
   * page's address names, or else the README. A phone shows the list, if the entry says so.
   */
  function showAddress() {
    const { path: kept, name, list } = history.state ?? {};
    const place = kept && hasFolder(fsRoots, kept)
      ? { path: kept, name: getDirItems(kept).find((item) => item.name === name)?.name }
      : placeAt(fsRoots, location.hash);
    // The disk may have changed since the entry was made.
    if (!place) history.replaceState(null, '', addressUrl(''));
    const shown = place ?? { path: [HOME] };
    recorded = featureOf(shown.path);
    showOnDisk(shown);
    if (list && isNarrow()) {
      showNarrowPane('files');
      focusPane('left');
    }
  }

  /* =======================================================================
     10. NORTON COMMANDER OPERATIONS (F2, ⇧F4, F5, F6, F7, F8)
     ======================================================================= */
  /** The side whose file list has the cursor: the right one only while it lists files. */
  function fileSide() {
    return state.activePane === 'right' && state.rightMode === 'dual' ? 'right' : 'left';
  }

  async function opCopyOrMove(isMove) {
    const srcSide = fileSide();
    focusPane(srcSide);
    // A phone shows one panel at a time, so each copy from the list shows where it lands.
    if (state.rightMode !== 'dual' || (isNarrow() && srcSide === 'left')) setRightMode('dual');
    const dstSide = srcSide === 'left' ? 'right' : 'left';
    const srcPath = srcSide === 'left' ? state.leftPath : state.rightPath;
    const dstPath = dstSide === 'left' ? state.leftPath : state.rightPath;
    const srcList = getDirItems(srcPath);
    const dstList = getDirItems(dstPath);
    const selName = srcSide === 'left' ? state.leftSelected : state.rightSelected;

    if (!selName || selName === '..') {
      showToast(`Select a file or folder to ${isMove ? 'move' : 'copy'}.`);
      return;
    }
    const item = srcList.find((x) => x.name === selName);
    if (!item) return;
    // As the app refuses: a folder can't go into itself or a folder inside it.
    if (item.type === 'dir' && isWithin(dstPath, [...srcPath, item.name])) {
      showToast(`“${item.name}” can’t be ${isMove ? 'moved' : 'copied'} into itself.`);
      return;
    }
    const row = listed(srcList).indexOf(item);
    const itemName = item.name; // Keep Both renames a moved item.
    const { name, stopped } = await transfer(item, {
      from: srcList, into: dstList, folder: folderName(dstPath), move: isMove, ask: askConflict
    });

    // Back may have left the folder while a taken name was asked about.
    const stayed = (side, path) => (side === 'left' ? state.leftPath : state.rightPath) === path;
    if (!srcList.includes(item) && stayed(srcSide, srcPath)) {
      const nextSel = itemOnRow(srcList, row);
      if (srcSide === 'left') state.leftSelected = nextSel ? nextSel.name : (srcPath.length > 1 ? '..' : null);
      else state.rightSelected = nextSel ? nextSel.name : (srcPath.length > 1 ? '..' : null);
    }
    if (name !== null && stayed(dstSide, dstPath)) {
      if (dstSide === 'left') state.leftSelected = name;
      else state.rightSelected = name;
    }

    renderAll();

    if (stopped) showToast(`Stopped ${isMove ? 'moving' : 'copying'} "${itemName}"`);
    else if (name === null) showToast(`Skipped "${itemName}"`);
    else {
      showToast(`${isMove ? 'Moved' : 'Copied'} "${name}" → ${dstPath.join('/')}`);
    }
  }

  const folderName = (pathArr) => pathArr[pathArr.length - 1].split('/').pop();

  const isWithin = (path, folder) => folder.every((name, i) => path[i] === name);

  /* The question a taken name raises, answered by the dialog's buttons. */
  let answerConflict = null;

  /** A file or folder as the question describes it, so that the two can be told apart. */
  function describeItem(item) {
    const modified = item.modified === 'Just now' ? 'just now' : item.modified;
    const kind = item.type === 'dir' ? 'folder' : `file, ${formatSize(item.size, 'file')}`;
    return `${kind}, modified ${modified}`;
  }

  function askConflict({ item, existing, folder, choices }) {
    const onItself = item === existing;
    document.getElementById('conflict-title').textContent = onItself
      ? `You’re putting “${existing.name}” where it already is.`
      : `An item named “${existing.name}” already exists in “${folder}”.`;
    document.getElementById('conflict-detail').textContent = onItself
      ? 'Keep Both makes a copy beside it.'
      : `New: ${describeItem(item)}\nExisting: ${describeItem(existing)}`;
    conflictAll.checked = false;
    const buttons = Array.from(conflictChoices.querySelectorAll('[data-choice]'));
    buttons.forEach((button) => {
      button.hidden = !choices.includes(button.dataset.choice);
      button.className = button.dataset.choice === choices[0] ? 'btn-primary' : 'btn-secondary';
    });
    openModal(conflictModal, buttons.find((button) => button.dataset.choice === choices[0]));
    return new Promise((resolve) => { answerConflict = resolve; });
  }

  function settleConflict(choice) {
    closeModal();
    answerConflict({ choice, applyToAll: choice !== 'stop' && conflictAll.checked });
  }

  /** The name New File offers, as the app does. */
  const NEW_FILE_NAME = 'untitled.txt';

  function opOpenPrompt(mode) {
    state.promptMode = mode;
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    if (mode === 'mkdir') {
      promptTitle.textContent = 'New Folder (F7)';
      promptHint.textContent = `Create inside: ${pathArr.join('/')}/`;
      promptInput.value = '';
      promptInput.placeholder = 'folder-name';
      promptSubmit.textContent = 'Create Folder';
    } else if (mode === 'newfile') {
      promptTitle.textContent = 'New File (⇧F4)';
      promptHint.textContent = `Create inside: ${pathArr.join('/')}/`;
      promptInput.value = NEW_FILE_NAME;
      promptInput.placeholder = NEW_FILE_NAME;
      promptSubmit.textContent = 'Create File';
    } else {
      const sel = getSelectedItem(side);
      if (!sel || sel.name === '..') return;
      promptTitle.textContent = 'Rename (F2)';
      promptHint.textContent = `Rename "${sel.name}"`;
      promptInput.value = sel.name;
      promptInput.placeholder = sel.name;
      promptSubmit.textContent = 'Rename';
    }
    openModal(promptModal, promptInput);
    // As in the app, typing over a new file's name keeps its extension.
    if (mode === 'newfile') promptInput.setSelectionRange(0, NEW_FILE_NAME.lastIndexOf('.'));
    else promptInput.select();
  }

  /** Opens a file just made in the editor, with the keyboard in it, as the app does. */
  function editNewFile(side, name) {
    if (side === 'right') {
      state.rightSelected = name;
      showSecondPanelFile();
    } else {
      state.leftSelected = name;
      renderAll();
    }
    showFileAs('edit');
  }

  /** How to put back each thing that's still in the Trash, the latest last. */
  const inTrash = [];

  function opTrash() {
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const list = getDirItems(pathArr);
    const selName = side === 'left' ? state.leftSelected : state.rightSelected;
    if (!selName || selName === '..') return;
    const idx = list.findIndex((x) => x.name === selName);
    if (idx === -1) return;

    const row = listed(list).indexOf(list[idx]);
    const removed = list.splice(idx, 1)[0];
    const nextSel = itemOnRow(list, row);
    if (side === 'left') state.leftSelected = nextSel ? nextSel.name : (pathArr.length > 1 ? '..' : null);
    else state.rightSelected = nextSel ? nextSel.name : (pathArr.length > 1 ? '..' : null);

    renderAll();
    const putBack = () => {
      // A second press of its button or of ⌘Z has nothing left to take back.
      const at = inTrash.indexOf(putBack);
      if (at < 0) return;
      inTrash.splice(at, 1);
      if (itemNamed(list, removed.name)) {
        showToast(`"${removed.name}" already exists.`);
        return;
      }
      list.splice(Math.min(idx, list.length), 0, removed);
      if (getDirItems(state.leftPath) === list) state.leftSelected = removed.name;
      if (getDirItems(state.rightPath) === list) state.rightSelected = removed.name;
      renderAll();
      announce(`Restored "${removed.name}"`);
    };
    inTrash.push(putBack);
    showToast(`Moved "${removed.name}" to Trash`, putBack, '. Press ⌘Z to undo.');
  }

  /* =======================================================================
     11. DIVIDER, FOCUS & MODE CONTROLS
     ======================================================================= */
  function setSplitPct(pct) {
    state.splitPct = clamp(pct, 20, 80);
    rootEl.style.setProperty('--left-pct', state.splitPct + '%');
    divider.setAttribute('aria-valuenow', String(Math.round(state.splitPct)));
  }

  /** The list with the cursor in a panel, or null if the panel shows something else. */
  const listOf = (side) => (side === 'left' ? leftTbody : state.rightMode === 'dual' ? document.getElementById('right-tbody') : null);

  // The current site loads this page out of reach behind its banner, and Safari would still let
  // it take the keyboard from there. The pane gets it once the page is shown.
  let waitingPane = null;
  window.addEventListener('focus', () => {
    if (waitingPane && !window.frameElement.inert) focusPane(waitingPane);
  });

  /** Makes a pane active and gives it the keyboard: its list's selected row, or else the panel. */
  function focusPane(side) {
    setActivePane(side);
    waitingPane = window.frameElement?.inert ? side : null;
    if (waitingPane) return;
    (listOf(side)?.querySelector('tr.selected') ?? (side === 'left' ? leftPane : rightPane)).focus({ preventScroll: true });
  }

  function setActivePane(side) {
    if (state.activePane === side) return;
    state.activePane = side;
    leftPane.classList.toggle('pane-focused', side === 'left');
    rightPane.classList.toggle('pane-focused', side === 'right');
    leftFocusPill.innerHTML = `<span class="focus-dot"></span>${side === 'left' ? 'ACTIVE' : 'TARGET'}`;
    const rp = rightHeader.querySelector('.focus-pill');
    if (rp) rp.innerHTML = `<span class="focus-dot"></span>${side === 'right' ? 'ACTIVE' : 'TARGET'}`;
  }

  /** Records what the right pane is to show and marks its buttons. */
  function markRightMode(mode) {
    if (mode === 'hex' && state.rightMode !== 'hex') state.textMode = state.rightMode === 'edit' ? 'edit' : 'preview';
    state.rightMode = mode;
    modeBtns.forEach((b) => {
      b.classList.toggle('active', b.dataset.mode === mode);
      b.setAttribute('aria-pressed', String(b.dataset.mode === mode));
    });
    document.getElementById('fk-f3').classList.toggle('active', mode === 'preview');
    document.getElementById('fk-f4').classList.toggle('active', mode === 'edit');
  }

  function setRightMode(mode) {
    markRightMode(mode);
    renderRightPane();
    if (isNarrow()) showNarrowPane('right');
  }

  const NARROW_WIDTH = 780; // matches the stylesheet's breakpoint
  const isNarrow = () => window.innerWidth < NARROW_WIDTH;

  function showMobileTab(tab) {
    // On a phone the second panel takes the preview's place, and the preview's tab brings that back.
    if (tab === 'right' && state.rightMode === 'dual') setRightMode('preview');
    showNarrowPane(tab);
  }

  /** The active pane, or on a phone, which shows one at a time, that one. */
  const paneInSight = () => (!isNarrow() ? state.activePane : bodyEl.classList.contains('mob-show-files') ? 'left' : 'right');

  /** On a phone, shows one pane at a time and marks its tab. */
  function showNarrowPane(tab) {
    const [shown, hidden] = tab === 'files' ? ['left', rightPane] : ['right', leftPane];
    // The keyboard goes along when the panel that has it is about to be hidden.
    const held = isNarrow() && hidden.contains(document.activeElement);
    bodyEl.classList.toggle('mob-show-files', tab === 'files');
    bodyEl.classList.toggle('mob-show-right', tab !== 'files');
    for (const [name, button] of Object.entries(mobTabs)) {
      button.classList.toggle('active', name === tab);
      button.setAttribute('aria-selected', String(name === tab));
      button.tabIndex = name === tab ? 0 : -1;
    }
    // The commands act on the active panel, which mustn't be one that's out of sight.
    if (isNarrow()) setActivePane(shown);
    if (held) focusPane(shown);
  }

  /** Shows the file as Quick View does, or closes it and shows the other panel's folder. */
  function toggleQuickView() {
    // Its Hex view is still Quick View; the editor's Hex isn't.
    const inQuickView = state.rightMode === 'preview' || (state.rightMode === 'hex' && state.textMode === 'preview');
    const shown = inQuickView && !(isNarrow() && bodyEl.classList.contains('mob-show-files'));
    setRightMode(shown ? 'dual' : 'preview');
  }

  /** Text and Hex from the keyboard: the panel that shows the file keeps it. */
  function showFileAs(mode) {
    setRightMode(mode);
    const editor = document.getElementById('edit-textarea');
    if (editor) editor.focus();
    else focusPane('right');
  }

  /** What each command does, by the app's name for it. Panels, Text and Hex depend on the focus. */
  const COMMANDS = {
    // With the second panel active, both act on the file under its cursor.
    browserView: () => (fileSide() === 'right' ? showSecondPanelFile() : toggleQuickView()),
    browserEdit: () => {
      if (fileSide() === 'right') showSecondPanelFile();
      setRightMode('edit');
    },
    browserRename: () => opOpenPrompt('rename'),
    browserCopyToOtherPanel: () => opCopyOrMove(false),
    browserMoveToOtherPanel: () => opCopyOrMove(true),
    browserNewFolder: () => opOpenPrompt('mkdir'),
    browserNewFile: () => opOpenPrompt('newfile'),
    browserTrash: opTrash,
    browserOpen: () => activateSelectedRow(fileSide()),
    browserParent: () => openParent(fileSide())
  };

  /**
   * What one panel moves, renames or trashes can be the other's folder or row: a panel then lists
   * the nearest folder still there, with its cursor on a row that is.
   */
  function catchUpWithDisk() {
    for (const side of ['left', 'right']) {
      let path = state[`${side}Path`];
      while (!hasFolder(fsRoots, path)) path = path.slice(0, -1);
      state[`${side}Path`] = path;
      const items = getDirItems(path);
      const name = state[`${side}Selected`];
      if (name === '..' ? path.length > 1 : items.some((item) => item.name === name)) continue;
      state[`${side}Selected`] = openingName(listed(items)) ?? (path.length > 1 ? '..' : null);
    }
  }

  function renderAll() {
    catchUpWithDisk();
    keepingFocus(() => {
      renderFileList('left', leftBreadcrumbs, leftTbody, leftFooterLeft);
      drawRightPane();
    });
    recordPlace();
  }

  /** Says `message` to a screen reader, which reads a change, so a repeat is made to differ. */
  function announce(message) {
    announcer.textContent = announcer.textContent === message ? `${message}\u00a0` : message;
  }

  /** How long a message stays. */
  const TOAST_MS = 4200;

  /** Shows a message and announces it, with `heard` for whatever only a screen reader needs. */
  function showToast(msg, undoFn, heard = '') {
    announce(msg + heard);
    popToast(msg, undoFn);
  }

  function popToast(msg, undoFn) {
    const el = document.createElement('div');
    el.className = 'toast';
    el.innerHTML = `<span>${escapeHtml(msg)}</span>`;
    if (undoFn) {
      const btn = document.createElement('button');
      btn.className = 'btn-secondary';
      btn.style.cssText = 'padding:2px 8px;font-size:11px;';
      btn.textContent = 'Undo';
      btn.addEventListener('click', () => {
        const held = el.contains(document.activeElement);
        undoFn();
        el.remove();
        // The button goes with its message, so the keyboard goes back to the panel.
        if (held) focusPane(paneInSight());
      });
      el.appendChild(btn);
    }
    toastContainer.appendChild(el);
    // Not from under the keyboard: a message with it stays until it leaves.
    setTimeout(() => {
      if (el.contains(document.activeElement)) el.addEventListener('focusout', () => el.remove());
      else el.remove();
    }, TOAST_MS);
    return el;
  }

  let focusBeforeModal = null;

  const openedModal = () => document.querySelector('.modal-backdrop.open');

  /** A dialog keeps the window behind it out of reach, of a screen reader too. */
  function setBehindModal(behind) {
    shell.inert = behind;
  }

  function openModal(modal, firstFocus) {
    focusBeforeModal = document.activeElement;
    setBehindModal(true);
    modal.classList.add('open');
    firstFocus.focus();
  }

  function closeModal() {
    const modal = openedModal();
    if (!modal) return;
    modal.classList.remove('open');
    setBehindModal(false);
    if (focusBeforeModal && focusBeforeModal.isConnected && focusBeforeModal !== bodyEl) focusBeforeModal.focus();
    else focusPane(state.activePane);
  }

  function openInstallModal() {
    openModal(installModal, document.getElementById('btn-copy-commands'));
  }

  /** Keeps Tab inside the open dialog and, in X-ray, its tag and details. */
  function wrapModalFocus(e, modal) {
    const own = Array.from(modal.querySelectorAll('a[href], button, input')).filter((el) => el.getClientRects().length);
    const stops = [...own, ...tagStops()];
    const at = stops.indexOf(document.activeElement);
    // A click on the dialog's text takes the focus off its controls.
    const from = at < 0 ? (e.shiftKey ? 0 : -1) : at;
    e.preventDefault();
    stops[(from + (e.shiftKey ? -1 : 1) + stops.length) % stops.length].focus();
  }

  /* =======================================================================
     12. EVENT WIRING
     ======================================================================= */
  modeBtns.forEach((btn) => btn.addEventListener('click', () => setRightMode(btn.dataset.mode)));
  mobTabFiles.addEventListener('click', () => showMobileTab('files'));
  mobTabRight.addEventListener('click', () => showMobileTab('right'));
  // As in any tab list, the arrows move between the tabs and show the one they reach.
  Object.entries(mobTabs).forEach(([name, button], index, tabs) => button.addEventListener('keydown', (e) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[e.key];
    if (!step) return;
    e.preventDefault();
    const [next, to] = tabs[(index + step + tabs.length) % tabs.length];
    showMobileTab(next);
    to.focus();
  }));

  leftPane.addEventListener('mousedown', () => setActivePane('left'));
  rightPane.addEventListener('mousedown', () => setActivePane('right'));

  // Draggable Divider
  let dragging = false;
  divider.addEventListener('pointerdown', (e) => {
    // Under the wipe's grip, the finger is the wipe's.
    if (wipe.holds(e)) return;
    dragging = true;
    divider.classList.add('dragging');
    divider.setPointerCapture(e.pointerId);
    e.preventDefault();
  });
  divider.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    const rect = workspace.getBoundingClientRect();
    const ratio = clamp((e.clientX - rect.left) / rect.width, 0.2, 0.8);
    setSplitPct(ratio * 100);
  });
  const endDrag = (e) => {
    if (!dragging) return;
    dragging = false;
    divider.classList.remove('dragging');
    try { divider.releasePointerCapture(e.pointerId); } catch (_) {}
  };
  divider.addEventListener('pointerup', endDrag);
  divider.addEventListener('pointercancel', endDrag);
  divider.addEventListener('dblclick', () => setSplitPct(50));

  // Bottom Bar Controls
  document.getElementById('fk-f2').addEventListener('click', COMMANDS.browserRename);
  document.getElementById('fk-f3').addEventListener('click', COMMANDS.browserView);
  document.getElementById('fk-f4').addEventListener('click', COMMANDS.browserEdit);
  document.getElementById('fk-new-file').addEventListener('click', COMMANDS.browserNewFile);
  document.getElementById('fk-f5').addEventListener('click', COMMANDS.browserCopyToOtherPanel);
  document.getElementById('fk-f6').addEventListener('click', COMMANDS.browserMoveToOtherPanel);
  document.getElementById('fk-f7').addEventListener('click', COMMANDS.browserNewFolder);
  document.getElementById('fk-f8').addEventListener('click', COMMANDS.browserTrash);

  // X-ray hears keys and clicks first, so that nothing on the page can stop them on their way.
  window.addEventListener('keydown', xray.keydown, true);
  window.addEventListener('keyup', xray.keyup, true);
  window.addEventListener('pointerdown', xray.pointerdown, true);
  window.addEventListener('contextmenu', xray.leave, true);
  // Not captured: every control's blur would pass through.
  window.addEventListener('blur', xray.leave);
  document.addEventListener('visibilitychange', () => { if (document.hidden) xray.leave(); });
  xrayToggleBtn.addEventListener('click', xray.toggle);
  xrayFab.addEventListener('click', xray.toggle);
  window.addEventListener('click', xray.click, true);
  // The wipe's grip is heard from here, under what lies over it.
  const OVER_THE_GRIP = '.modal-backdrop, .theme-panel, .toast';
  window.addEventListener('touchstart', (e) => {
    if (!e.target.closest(OVER_THE_GRIP)) wipe.press(e);
  }, { passive: true });
  // Not passive: a finger the grip takes is kept from scrolling and from clicking.
  window.addEventListener('touchmove', wipe.move, { passive: false });
  window.addEventListener('touchend', wipe.release, { passive: false });
  window.addEventListener('touchcancel', wipe.release);
  // The tags let a finger through, to scroll, so a tap on one is heard from here too.
  window.addEventListener('pointerdown', tagTouch.pointer, true);
  window.addEventListener('pointermove', tagTouch.pointer, { passive: true });
  window.addEventListener('touchstart', (e) => {
    if (!e.target.closest('.theme-panel, .toast')) tagTouch.press(e);
  }, { passive: true });
  window.addEventListener('touchmove', tagTouch.move, { passive: true });
  window.addEventListener('touchend', tagTouch.release, { passive: false });
  // Followed while X-ray is off too, so that its light starts where the pointer is.
  window.addEventListener('pointermove', (e) => {
    xrayLight.style.setProperty('--pointer-x', `${e.clientX}px`);
    xrayLight.style.setProperty('--pointer-y', `${e.clientY}px`);
  }, { passive: true });

  // Download Modal
  document.getElementById('btn-open-download').addEventListener('click', openInstallModal);
  document.getElementById('btn-close-install').addEventListener('click', closeModal);
  async function copyBuildCommands() {
    try {
      await navigator.clipboard.writeText(document.getElementById('install-commands').textContent);
      showToast('Copied the commands');
    } catch (_) {
      showToast('Your browser blocked copying. Select the commands instead.');
    }
  }
  document.getElementById('btn-copy-commands').addEventListener('click', copyBuildCommands);
  document.getElementById('btn-copy-build').addEventListener('click', copyBuildCommands);

  conflictChoices.addEventListener('click', (e) => {
    const button = e.target.closest('[data-choice]');
    // A double click answers one question, not the next one too.
    if (button && e.detail <= 1) settleConflict(button.dataset.choice);
  });

  // Prompt Modal (Mkdir / Rename)
  document.getElementById('btn-close-prompt').addEventListener('click', closeModal);
  document.getElementById('btn-cancel-prompt').addEventListener('click', closeModal);
  promptForm.addEventListener('submit', (e) => {
    e.preventDefault();
    const val = promptInput.value.trim().replace(/\//g, '');
    if (!val) return;
    if (val === '.' || val === '..') { showToast(`"${val}" can't be a file's name.`); return; }
    const side = fileSide();
    const pathArr = side === 'left' ? state.leftPath : state.rightPath;
    const list = getDirItems(pathArr);

    if (state.promptMode === 'mkdir') {
      if (itemNamed(list, val)) { showToast(`"${val}" already exists.`); return; }
      list.push({ name: val, type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 0, modified: 'Just now', children: [] });
      if (side === 'left') state.leftSelected = val; else state.rightSelected = val;
      showToast(`Created folder "${val}/"`);
    } else if (state.promptMode === 'newfile') {
      if (itemNamed(list, val)) { showToast(`"${val}" already exists.`); return; }
      list.push(emptyFile(val));
      closeModal();
      openingFromList(side, val, () => editNewFile(side, val));
      // The editor that opens shows it, so only a screen reader is told.
      announce(`Created file "${val}"`);
      return;
    } else if (state.promptMode === 'rename') {
      const sel = getSelectedItem(side);
      const taken = itemNamed(list, val);
      if (taken && taken !== sel) { showToast(`"${val}" already exists.`); return; }
      if (sel) {
        sel.name = val;
        if (side === 'left') state.leftSelected = val; else state.rightSelected = val;
        showToast(`Renamed to "${val}"`);
      }
    }
    closeModal();
    renderAll();
  });

  /** How far an arrow scrolls what the right panel shows. */
  const SCROLL_STEP = 40;

  /** Scrolls the file the right panel shows, by a key pressed on the panel itself. */
  function scrollShown(e) {
    const shown = rightBody.querySelector('.right-scroll');
    const to = shown && {
      ArrowUp: shown.scrollTop - SCROLL_STEP, ArrowDown: shown.scrollTop + SCROLL_STEP,
      PageUp: shown.scrollTop - shown.clientHeight, PageDown: shown.scrollTop + shown.clientHeight,
      Home: 0, End: shown.scrollHeight
    }[e.key];
    if (to === undefined || to === null) return;
    e.preventDefault();
    shown.scrollTop = to;
  }

  // Keyboard Shortcuts & Navigation
  const DIVIDER_KEY_STEP = 5; // percent of the window
  // After a click on a button, the keyboard goes on working the panes.
  document.addEventListener('click', (e) => {
    const clicked = e.detail > 0 && e.target instanceof Element && e.target.closest('button:not([popovertarget])');
    const focused = document.activeElement;
    // A tag keeps the keyboard, for its details.
    if (!clicked || tagsLayer.contains(clicked) || openedModal() || (focused && focused.matches('input, textarea'))) return;
    focusPane(state.activePane);
  });
  [['left', leftPane], ['right', rightPane]].forEach(([side, pane]) => {
    pane.addEventListener('focusin', () => setActivePane(side));
  });

  window.addEventListener('keydown', (e) => {
    // The Theme panel keeps its own keys: arrows move between choices and Escape closes it.
    if (themePanel.matches(':popover-open')) return;
    const modal = openedModal();
    if (modal) {
      const asking = modal === conflictModal;
      // Escape stops the operation, as in the app.
      if (e.key === 'Escape') asking ? settleConflict('stop') : closeModal();
      else if (e.key === 'Tab') wrapModalFocus(e, modal);
      // A held Return answers one question, not every one after it. A held F5 would reload the
      // page, and a held F6 moves to the address bar in some browsers.
      else if (asking && ((e.key === 'Enter' && e.repeat) || e.key === 'F5' || e.key === 'F6')) e.preventDefault();
      return;
    }
    if (e.key === 'Escape') {
      wipe.close();
      // From the editor, back to the files.
      if (e.target instanceof Element && e.target.matches('textarea')) focusPane('left');
      return;
    }
    const command = commandFor(e);
    // A screen reader can focus a row that isn't selected, and the key is meant for that row.
    const row = document.activeElement?.closest('tr.file-row');
    if (row && !row.classList.contains('selected') && (command || e.key.startsWith('Arrow'))) {
      const side = leftPane.contains(row) ? 'left' : 'right';
      state[`${side}Selected`] = row.dataset.name;
      state.hexCursor = 0;
      setActivePane(side);
      renderAll();
    }
    const focused = document.activeElement;
    if (command === 'editorModeText' || command === 'editorModeHex') {
      if (state.rightMode === 'dual') return;
      e.preventDefault();
      // The app binds these two in the editor and Quick View, not in a file list.
      if (state.activePane !== 'right' && !rightPane.contains(focused)) showToast('Press Tab first: Text and Hex work in the panel that shows the file, as in the app.');
      else if (command === 'editorModeHex') showFileAs('hex');
      else if (state.rightMode === 'hex') showFileAs(state.textMode);
      return;
    }
    if (focused !== null && focused.matches('input, textarea')) return;

    // A focused button or link keeps its own Return and Tab.
    const onControl = focused !== null && focused.closest('a, button, summary, #divider') !== null;
    if (onControl && (e.key === 'Enter' || e.key === 'Tab')) return;
    const held = e.metaKey || e.ctrlKey || e.altKey;
    if (inTrash.length && e.metaKey && !e.ctrlKey && !e.altKey && !e.shiftKey && e.key === 'z') {
      e.preventDefault();
      inTrash.at(-1)();
      return;
    }
    if (!held && focused === divider && (e.key === 'ArrowLeft' || e.key === 'ArrowRight')) {
      e.preventDefault();
      setSplitPct(state.splitPct + (e.key === 'ArrowLeft' ? -DIVIDER_KEY_STEP : DIVIDER_KEY_STEP));
      return;
    }

    if (command === 'switchPanel') {
      // Locked in X-ray, Tab goes from a pane to the tags, which a phone has none of.
      const stop = rootEl.dataset.xray === 'locked' && !e.shiftKey && tagStops()[0];
      if (stop) { e.preventDefault(); stop.focus(); return; }
      // A narrow window shows one panel at a time, so there's no other one to go to.
      if (isNarrow()) return;
      // Tab goes on from the left panel to the right one, and Shift-Tab back. Every other Tab is the
      // browser's, so that it goes through the whole page and is never caught in the panels.
      const side = e.shiftKey ? 'right' : 'left';
      const panel = side === 'left' ? leftPane : rightPane;
      if (focused !== panel && !listOf(side)?.contains(focused)) return;
      e.preventDefault();
      focusPane(e.shiftKey ? 'left' : 'right');
      return;
    }
    if (command) {
      // In the app's editor, in Text or Hex, these keys find the next match, which the mock can't.
      const inEditor = state.rightMode === 'edit' || (state.rightMode === 'hex' && state.textMode === 'edit');
      if (command === 'browserView' && state.activePane === 'right' && inEditor) return;
      e.preventDefault();
      COMMANDS[command]();
      return;
    }
    if (held) return;
    // A panel that shows a file keeps its own keys: they move the bytes' cursor or scroll.
    if (state.activePane === 'right' && state.rightMode !== 'dual') {
      if (hexKeys && (focused === rightPane || focused?.closest('#hex-grid'))) {
        if (hexKeys(e.key)) e.preventDefault();
      } else if (focused === rightPane) {
        scrollShown(e);
      }
      return;
    }
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;

    const side = fileSide();
    const tbody = listOf(side);
    if (!tbody) return;
    const rows = Array.from(tbody.querySelectorAll('tr.file-row'));
    if (!rows.length) return;
    const curName = side === 'left' ? state.leftSelected : state.rightSelected;
    const idx = Math.max(0, rows.findIndex((r) => r.dataset.name === curName));
    const step = e.key === 'ArrowDown' ? 1 : -1;
    const next = rows[clamp(idx + step, 0, rows.length - 1)];
    e.preventDefault();
    if (side === 'left') state.leftSelected = next.dataset.name; else state.rightSelected = next.dataset.name;
    state.hexCursor = 0;
    renderAll();
    // A focused button or link keeps the keyboard; otherwise it goes with the selected row.
    if (!onControl) listOf(side).querySelector('tr.selected').focus();
  });

  // Back, Forward, a link and an edit of the address all arrive here.
  const ownPath = location.pathname;
  window.addEventListener('popstate', () => {
    // The current site opens this page without a load. If this one was then loaded by itself, as
    // by a reload, Back only changes the address to that site's.
    if (location.pathname !== ownPath) {
      location.reload();
      return;
    }
    // A question left open is answered first: Stop, so that nothing more is changed.
    if (openedModal() === conflictModal) settleConflict('stop');
    else closeModal();
    showAddress();
  });

  window.addEventListener('resize', showWindowFacts, { passive: true });

  // The tags follow their parts through whatever moves or redraws them while they're in sight.
  function followParts() {
    if (isXRayOn() || wipe.showing()) tags.redraw();
  }
  window.addEventListener('resize', followParts, { passive: true });
  /** Hears an event of the page's, and not of the wipe's copy of it. */
  const ofThePage = (listen) => (event) => {
    if (!wipeLayer.contains(event.target)) listen(event);
  };
  const fadeFab = fadeOnScroll(xrayFab);
  // Captured: scrolls and image loads don't bubble.
  document.addEventListener('scroll', ofThePage((e) => {
    fadeFab(e);
    twin.scrolled(e.target);
    followParts();
  }), { capture: true, passive: true });
  document.addEventListener('load', ofThePage(() => {
    // A picture has its first capture, or another theme's.
    pictureLayer.refresh();
    followParts();
  }), { capture: true });
  const changes = new MutationObserver(() => {
    if (wipe.showing()) twin.draw(shell);
    overflow.refresh();
    followParts();
  });
  document.querySelectorAll('.app-shell, .modal-backdrop').forEach((el) => {
    changes.observe(el, { childList: true, subtree: true, attributes: true, characterData: true });
  });
  const sizes = new ResizeObserver(() => {
    refreshLayers();
    followParts();
  });
  [leftPane, rightPane].forEach((el) => sizes.observe(el));

  /* =======================================================================
     13. IMMEDIATE INITIALIZATION
     ======================================================================= */
  showWindowFacts();
  setSplitPct(50);
  if (isNarrow()) showNarrowPane('right');
  // The first drawing: the folder the page's address names, or the README.
  showAddress();
})();
