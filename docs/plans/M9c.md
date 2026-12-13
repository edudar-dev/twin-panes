# M9c plan: Markdown mode

_Status: draft 2026-11-30, waiting on M9a. The parser, renderer, layout and remote images
are decided (review decisions 1–4); items marked *(after M9a step 0)* are settled when
M9a's spike reports. Nothing here starts before M9a step 15 (the text view syncs both
ways), except this plan's own spike (step 0)._

M9 is three milestones (PLAN.md §6): M9a (text mode and find/replace,
[M9a.md](M9a.md)), M9b (large-text viewer) and M9c (this plan). M9c builds on M9a's text
view; M9b does not.

## Context

PLAN.md §6 (M9c) asks for source highlighting, a preview (renderer per §4.10),
split/toggle and find/replace. §4.10 names Apple's `swift-markdown` as the parser,
renders the preview in the same item, never a separate window (D7), and leaves two
choices open: the preview renderer and the source highlighter. M9a's out-of-scope list
(decided 2026-11-30) adds **one highlighter** for Markdown and the structured formats
Quick View colors (JSON, XML, plist, YAML, TOML, CSV, TSV, `.properties`), with colors
that are only drawn and recoloring after edits; M9a's spike measures its cost (M9a D-a).

What M9c can build on once M9a is done:
- **The text mode** (M9a D-e to D-g): `TextModeViewController` in `TextEditKit`, the sync
  layer between `NSTextView` and the session, `TextByteMap`, line numbers, wrapping.
- **The editor item and switcher** (M9a D-f): `EditorItem`, the `Text | Hex` control with
  ⌃⌘T and ⌃⌘H, ⌃⌘M kept free for Markdown, `EditorState` version 3, the Text menu (D-n).
- **Find and replace** (M9a D-k, D-l): the replace row, `TextSearch`, Replace All as one
  undo step.
- **Tokenizers** in `TwinPanesCore` emitting `SyntaxToken` (UTF-16 `NSRange` and a
  `SyntaxTokenKind`): `YAMLTokenizer`, `TOMLTokenizer`, `PropertiesTokenizer`,
  `JSONFormatter`'s lexer, `XMLFormatter`, `DelimitedFormatter` (M7b D-c).
- **Folder access:** `FolderGrants.scope(covering:)` in `TwinPanesCore`.

What is missing or in the way, found while planning:
- Nothing parses or colors Markdown.
- JSON and CSV/TSV tokens exist only on the formatting path; colors in the editor need
  tokens over the unformatted text.
- `StructuredSyntaxPalette` is internal to `BrowserKit`, which `TextEditKit` can't
  import.
- The package has no external dependencies yet; `swift-markdown` is the first (it
  brings `swift-cmark`, a C library).
- The app has no network entitlement (`Config/TwinPanes.entitlements`).
- ⇧⌘P is the app-scope preview-pane toggle (D59). §9 (from M7) already plans for M9c to
  override it inside the editor's scope.

**Done when** (PLAN.md §6): a few-MB README can be edited with a live preview and no
stalls. Also: switching between Markdown, Text and Hex loses no data; the preview never
runs page scripts or loads anything from the network; all of it proven in the smoke test
on real files in the sandboxed app.

## Decisions

### D-a: a short spike proves the web view in the sandbox (step 0)

A throwaway prototype (not committed) whose results go into this file before step 4. It
proves, in the sandboxed app on macOS 15, 26 and 27:
- `WKWebView` renders a generated page with no network entitlement.
- A custom URL scheme handler serves an image next to the Markdown file under a folder
  grant.
- With `allowsContentJavaScript = false`, scripts the app injects
  (`callAsyncJavaScript` in the `.defaultClient` content world) still run, and a script
  message handler reports the scroll position.
- Replacing one block of the page keeps the scroll position.

It measures, on the dev Mac and a CI runner: parse and HTML time, and the main-thread
cost of patching one block, for READMEs of 1, 2, 4 and 8 MB; the WebKit processes'
footprint. From these it sets the **Markdown limit** (start: 4 MB, §4.10's "a few MB")
and the render debounce (start: 200 ms), for review.

### D-b: parsing with `swift-markdown` (`TextEditKit`)

`swift-markdown` is pinned to an exact version in `Package.swift` and is a dependency of
`TextEditKit` only; `TwinPanesCore` stays dependency-free. It parses for the preview
only, with GitHub Flavored Markdown: tables, task lists, strikethrough, autolinks. It
must build for x86_64 (CodeQL) and with Xcode 16, 26 and 27.

### D-c: one highlighter, two kinds of tokenizer

- **`MarkdownTokenizer`** (`TwinPanesCore`): line-oriented, with a start state per line
  (inside a fenced code block, inside an HTML block). It emits tokens for headings,
  emphasis, strong, inline code, code blocks, links and images, block quotes, list
  markers and thematic breaks; `SyntaxTokenKind` gains these kinds. It is incremental:
  after an edit it tokenizes again from the edited line until a line's start state
  matches the one it had. It is approximate by design, since it only colors; the preview
  uses the real parser.
- **Structured formats** in Text mode, picked by `PreviewClassifier`'s
  `StructuredFormat`: the existing tokenizers over the whole text, off the main actor on
  an immutable copy, debounced. Until the result arrives, the previous tokens are shifted
  by the edits made since; a result for an older text (its generation changed) is
  dropped. JSON and CSV/TSV get tokenize-only entries.
- **`SyntaxHighlighter`** (`TextEditKit`) applies tokens to the visible range only, as
  rendering attributes (TextKit 2) or temporary attributes (TextKit 1) *(after M9a
  step 0)*. It never sets storage attributes, so neither the text nor the bytes change.
  Above a coloring limit *(after M9a step 0)* nothing is colored.
- **The palette** moves to `WorkspaceKit` as a public `SyntaxPalette`, shared by Quick
  View and the editor, with entries for the Markdown kinds.
- **Colors only:** headings are not larger in the source, since rendering attributes
  can't change fonts. The preview shows the rendered sizes.

### D-d: Markdown mode reuses the tab's text view (`TextEditKit`)

`MarkdownModeViewController` hosts the tab's `TextModeViewController` view (re-parented)
beside a `MarkdownPreviewView` in an `NSSplitView`. There is one text storage, one
`TextByteMap` and one sync layer per tab, so switching between Text and Markdown decodes
nothing. The Source layout differs from Text mode only by the Markdown colors and the
layout control.

### D-e: the switcher, the layout and their keys (`EditorKit`, app)

- **Switcher:** `Markdown | Text | Hex` wherever the file can be shown as Text (M9a D-f);
  Markdown is disabled above the Markdown limit, with the tooltip "Too large for
  Markdown preview". View › Markdown, ⌃⌘M (`editor.mode.markdown`), in the editor's
  scope.
- **Default mode** when a new editor tab opens a file: Markdown when its `UTType`
  conforms to `net.daringfireball.markdown` and it is under the Markdown limit;
  otherwise M9a's rule (Text or Hex). An open tab keeps its mode.
- **Layout:** a `Source | Split | Preview` segmented control in the editor header,
  shown in Markdown mode only, and View › Markdown Layout › Source, Split, Preview
  (`editor.markdown.layout.source`, `.split`, `.preview`). Split by default, source on
  the leading side.
- **⇧⌘P** (`editor.markdown.togglePreview`, editor scope, overriding D59's app-scope
  ⇧⌘P as §9 planned): from Split or Preview it goes to Source; from Source it returns to
  the last layout that showed the preview (Split at first).
- **Restoration:** `EditorState` version 4 adds the Markdown mode, the layout and the
  split fraction. Version 3 states come back as they were saved.

### D-f: the preview (`TextEditKit`)

- **`MarkdownHTML`** turns the AST into HTML one top-level block at a time. Each block
  carries a stable id and a `data-line` attribute from its `SourceRange`. Text is
  escaped; heading ids are slugged as GitHub does, so `#anchor` links work; code blocks
  are monospaced with a `language-` class and no coloring (§9); task-list items show
  disabled checkboxes. It is pure and unit-tested.
- **Raw HTML passes through**, made safe by the page rather than by a sanitizer:
  `allowsContentJavaScript = false`; a Content Security Policy of
  `default-src 'none'; img-src tp-md: data:; style-src 'unsafe-inline' tp-md:;
  form-action 'none'`; `websiteDataStore = .nonPersistent()`; the navigation delegate
  cancels every navigation after the first load and routes link clicks (D-g).
- **Stylesheet:** a bundled `TextEditKit` resource that follows `prefers-color-scheme`,
  so the preview switches with Light and Dark Mode.
- **Live updates:** an edit schedules a render after the debounce (D-a). Parsing and HTML
  generation run off the main actor on an immutable copy of the text. The main actor
  compares block ids and replaces only the changed blocks through an injected script; a
  result for an older text is dropped. The page loads in full only when first shown or
  when the stylesheet changes.
- **Scroll sync** (Split only): the source's top visible line picks the preview block by
  `data-line`, interpolated within the block; the preview's scroll reaches the source
  through the message handler. A one-shot guard stops each side echoing the other.

### D-g: images and links (`TextEditKit`, app)

- **Local images** are served by a `tp-md:` scheme handler: a path relative to the
  Markdown file's folder, image `UTType`s only, at most 32 MB, read off the main actor
  under `FolderGrants.scope(covering:)`. When no grant covers the folder, the preview
  shows a banner: "Images next to this file need access to its folder", with Grant
  Access…. The app injects the open-panel flow, since `EditorKit` can't import
  `BrowserKit`'s `AccessRequest`.
- **Remote images** (`http`, `https`) are never fetched: there is no network
  entitlement and the CSP forbids it. They show as a placeholder box with the alt text
  and the host.
- **Links:** `#anchor` scrolls the preview; `http`, `https` and `mailto` open in the
  default app (`NSWorkspace`); a relative link to a file opens it in an editor tab as
  File › Open does, when access allows; other schemes do nothing.

### D-h: find and replace (`EditorKit`)

- **Source and Split:** the bar is M9a's text find and replace on the source (D-k); a
  match that scrolls the source scrolls the preview through the sync.
- **Preview:** the bar finds in the rendered page (`WKWebView.find`), find only. The
  replace row is hidden and the count reads "Found" or "Not found", since WebKit gives no
  count.
- **Switching layout or mode** with the bar open keeps the field's text and drops results
  and highlights, as M9a's mode switch does.

## Commits

Each at most 250 changed lines, verified alone, stopping for review before each commit.
The order puts colors first (usable in Text mode on their own), then the preview, then
the Markdown mode that shows it, so each increment can be exercised in the app.

### Part A: the spike

0. **Spike** (not committed): D-a's checks and measurements; results, the Markdown limit
   and the debounce recorded in this file (a `Plans:` commit) and reviewed before step 4.

### Part B: colors

- [ ] 1. **Core: `MarkdownTokenizer`** (D-c): the kinds, line states, incremental
     tokenizing. Tests: each construct, a fence opened and closed by edits, incremental
     against full tokenizing fuzzed over random edits.
- [ ] 2. **Core, WorkspaceKit, BrowserKit: shared palette and tokenize-only entries**
     (D-c): `SyntaxPalette` moved and made public, Markdown colors; tokenize-only JSON and
     CSV/TSV. Quick View's behaviour doesn't change.
- [ ] 3. **TextEditKit: `SyntaxHighlighter`** (D-c): visible-range application, off-main
     tokenizing with generation checks and shifted tokens; structured formats colored in
     Text mode. Usable in the app from here.

### Part C: the preview

- [ ] 4. **Package, TextEditKit: `MarkdownHTML`** (D-b, D-f): adds `swift-markdown`;
     blocks, ids, `data-line`, escaping, raw HTML, GFM, image and link rewriting. Tests
     per construct.
- [ ] 5. **TextEditKit: `MarkdownPreviewView`** (D-f): the web view's configuration, CSP,
     stylesheet resource, navigation policy and a full render.

### Part D: the mode

- [ ] 6. **EditorKit, App: Markdown in the switcher** (D-d, D-e): the segment, ⌃⌘M, the
     default mode, the limit, the Source layout with Markdown colors, `EditorState`
     version 4. Viewable from here.
- [ ] 7. **EditorKit, App: the layout control and ⇧⌘P** (D-e): Source | Split | Preview,
     View › Markdown Layout, the ⇧⌘P override, the split fraction restored.
- [ ] 8. **TextEditKit: live updates** (D-f): debounce, off-main render, block patching,
     stale results dropped; the main-thread cost measured and recorded in the commit.
- [ ] 9. **TextEditKit: scroll sync** (D-f).
- [ ] 10. **TextEditKit, App: images and links** (D-g): the scheme handler, the access
      banner and injected grant flow, remote placeholders, link routing.
- [ ] 11. **EditorKit: find in the Preview layout** (D-h).

### Part E: proving it

- [ ] 12. **Smoke: Markdown mode in the running app**: F4 on a README opens Markdown in
      Split; typing into a 4 MB README updates the preview and stays under the stall
      gate; a one-block edit patches the page without a reload and keeps its scroll;
      ⌃⌘M, ⌃⌘T, ⌃⌘H and ⇧⌘P through the real menus; the layout restored; a sibling image
      served with a grant and the banner without one; a remote image stays a placeholder
      and no request is made; a raw `<script>` doesn't run; find and replace in Split,
      find in Preview; YAML and JSON colored in Text mode; a save leaves untouched bytes
      as they were.
- [ ] 13. **Docs**: PLAN.md decisions (the next free D numbers); §4.10 As built (the "To
      decide" resolved); §4.11 (⌃⌘M, ⇧⌘P in the editor's scope, the View items); §6 row;
      §9 (Quick View rendering Markdown with this renderer, coloring inside code blocks,
      math and diagrams, a raw-HTML sanitizer, remote images as an opt-in); README;
      DEVELOPMENT.md (the dependency, the `TextEditKit` resource); this file's status.

## Out of scope

- Loading remote images, and any entitlement change.
- JavaScript in the preview (math, Mermaid diagrams).
- Coloring inside code blocks; source code highlighting stays deferred (§9, from M7b).
- Quick View's Markdown preview: it stays Quick Look (§9).
- Export to HTML or PDF, and printing.
- Editing in the preview.
- Markdown above the limit: it opens in Text, or in M9b's viewer above the text
  threshold.

## Review decisions

1. ~~**D-b: the parser**~~ Decided 2026-11-30: `swift-markdown`, the first external
   dependency, pinned exactly, in `TextEditKit` only.
2. ~~**D-f: the renderer**~~ Decided 2026-11-30: `WKWebView` with generated HTML.
3. ~~**D-e: the layout**~~ Decided 2026-11-30: a `Source | Split | Preview` control.
4. ~~**D-g: remote images**~~ Decided 2026-11-30: blocked, shown as a placeholder; no
   entitlement change.
5. **D-e: the switcher** shows `Markdown | Text | Hex` for every file Text can show, not
   only Markdown files.
6. **D-f: raw HTML** passes through under the CSP with page scripts off, rather than
   through a sanitizer.
7. **D-h: find in the Preview layout** searches the page (find only), rather than
   switching to Split to search the source.
8. **D-e: ⇧⌘P** hides the preview, and from Source returns to the last layout that
   showed it.
9. **D-a: starting values**: a 4 MB Markdown limit and a 200 ms debounce, set by step 0.

## Verification

- **Automated:** after every code commit, the checks in `AGENTS.md` ("Verifying"),
  selective before each local commit and full before pushing, on macOS 15, 26 and 27
  through CI. The incremental-tokenizer fuzz (step 1) and the `MarkdownHTML` tests
  (step 4) run in the unit suite; the smoke test (step 12) proves the behaviour in the
  sandboxed app.
- **By hand** (not automatable on CI): typing feel in a large README in Split, the
  preview following Light and Dark Mode, and the grant flow on a real folder.
