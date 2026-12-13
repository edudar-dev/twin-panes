# M9c plan: Markdown mode

_Status: revised 2026-12-13 after `#120`, `#122`, `#123` and `#129` landed Markdown source
mode and AST-based source highlighting on `main`. Step 0 (the WebKit sandbox spike) gates
preview implementation (steps 3–11); Text-mode structured highlighting (steps 1–2) has no
WebKit dependency._

M9 is three milestones (PLAN.md §6): M9a (text mode and find/replace,
[M9a.md](M9a.md)), M9b (large-text viewer, [M9b.md](M9b.md)) and M9c (this plan). M9c
builds on M9a's text view; M9b does not.

## Context

PLAN.md §6 (M9c) asks for source highlighting, a rendered preview (§4.10), split/toggle and
find/replace. PLAN.md §4.10 (updated by `#120`) sets the parser (`swift-markdown`),
renderer (`WKWebView` with escaped generated HTML, raw HTML omitted, page JS disabled,
restrictive CSP), relative image resource boundaries (parent-folder grant, 8 MiB/image,
64 MP aggregate decoded pixels), and delivery budgets (3 MiB source cap, ≤ 1 s debounced
preview at 2 MiB, calibrated stall gate, ≤ 512 MiB combined app and WebKit footprint).

M9c also delivers **Text-mode structured highlighting** for the structured formats Quick
View colors (JSON, XML, plist, YAML, TOML, CSV, TSV, `.properties`), sharing the viewport
rendering-attribute highlighter with Markdown source mode.

Already shipped on `main` (`#120`, `#122`, `#123`, `#129`):
- **Dependencies:** `swift-markdown` (`0.7.1`) and `swift-cmark` (`0.9.0`) pinned in
  `Package.swift` under `TextEditKit` only; `TwinPanesCore` stays dependency-free.
- **Mode & switcher:** `EditorMode.markdown` (3 MiB limit, `EditorMode.markdownByteLimit`),
  a temporary 3-way `Text | Hex | Markdown` switcher (superseded by D-e / `#130` below,
  which simplifies the primary switcher back to `Text | Hex` everywhere), and `"markdown"`
  persisted in `EditorState` v3.
- **Source highlighting & palette:** `StructuredSyntaxPalette` is public in
  `WorkspaceKit`; `MarkdownSource` parses with `swift-markdown` (guarded by an iterative
  `cmark-gfm` 128-ancestor nesting cap); `MarkdownHighlighting` applies viewport-only
  foreground rendering attributes off the main actor after a 160 ms debounce.
- **Core primitives:** `TextModeViewController`, `TextByteMap`, `TextSearch`, `FindBarView`,
  `FolderGrants.scope(covering:)`, `PreviewClassifier.StructuredFormat`, and the
  structured tokenizers/formatters (`YAMLTokenizer`, `TOMLTokenizer`,
  `PropertiesTokenizer`, `XMLFormatter.tokenize`, `JSONFormatter`, `DelimitedFormatter`).

What remains for M9c:
- Tokenize-only entries for JSON and CSV/TSV (plus a unified `StructuredTokenizer` entry
  point in `TwinPanesCore`), and generalizing `MarkdownHighlighting` into a shared
  `SyntaxHighlighter` that shifts tokens across edits and colors structured formats in
  Text mode up to 3 MiB.
- `MarkdownHTML` (escaped GFM HTML generation, raw HTML omitted, block IDs, `data-line`,
  anchor slugs, depth-guard fallback) and `MarkdownPreviewView` (`WKWebView`, CSP,
  stylesheet, navigation policy, block patching, bidirectional scroll sync).
- `MarkdownModeViewController` hosting the tab's `TextModeViewController` beside
  `MarkdownPreviewView`, the `Source | Split | Preview` header control, View › Markdown
  Layout, the Markdown-scoped `⇧⌘P` override, Preview-only read-only state, and
  `EditorState` v4.
- `tp-md:` local image serving (raster-only via `ImageIO`, parent-folder confinement,
  8 MiB / 64 MP caps, `FolderGrants` reuse and grant banner), remote/blocked placeholders,
  and link routing.
- Preview-layout find (`WKWebView.find`) and full sandboxed smoke verification.

**Done when** (PLAN.md §6, §4.10): a 2–3 MiB README can be edited with a live preview
within the §4.10 budgets (≤ 1 s debounced preview at 2 MiB, calibrated stall gate,
≤ 512 MiB combined footprint); switching between Markdown, Text and Hex loses no data;
the preview omits raw HTML, never runs page scripts, never loads from the network, and
enforces parent-folder confinement and image caps; structured formats are colored in Text
mode; all proven in the smoke test on real files in the sandboxed app.

## Decisions

### D-a: a short spike proves the web view and budgets in the sandbox (step 0)

A throwaway prototype (not committed) whose results go into this file before step 3. It
proves, in the sandboxed app on macOS 15, 26 and 27:
- `WKWebView` renders a generated page with no network entitlement and CSP
  `default-src 'none'; img-src tp-md:; style-src tp-md:; form-action 'none'`.
- A `tp-md:` custom URL scheme handler serves a raster image inside the Markdown file's
  parent folder under a `FolderGrants` scope.
- With `allowsContentJavaScript = false`, app-injected scripts (`callAsyncJavaScript` in
  the `.defaultClient` content world) still run, and a `WKScriptMessageHandler` reports
  the preview's scroll position.
- Replacing one top-level block in the DOM preserves the preview's scroll position.

It measures, on the dev Mac (and validates against PLAN.md §4.10 budgets): parse and HTML
generation time, main-thread cost of patching one block, and combined app + WebKit
process footprint (`phys_footprint`) for representative READMEs of 1, 2 and 3 MiB. If any
budget fails (1 s at 2 MiB, calibrated stall limit, 512 MiB combined footprint), lower
`EditorMode.markdownByteLimit` or adjust the render debounce (start: 200 ms) before
proceeding.

### D-b: parsing with `swift-markdown` (`TextEditKit`)

Already pinned in `Package.swift`: `swift-markdown` (`0.7.1`) and `swift-cmark` (`0.9.0`)
are dependencies of `TextEditKit` only; `TwinPanesCore` stays dependency-free. Both
`MarkdownSource` and `MarkdownHTML` share the iterative `cmark-gfm` nesting guard
(maximum 128 ancestors) before converting to the `swift-markdown` AST, with GFM
extensions enabled (tables, task lists, strikethrough, autolinks). Must continue to build
for `x86_64` (CodeQL) and Xcode 16, 26 and 27.

### D-c: one shared `SyntaxHighlighter` for Markdown and structured Text mode

- **Keep AST-based `MarkdownSource`** (`TextEditKit`, shipped in `#123`) for Markdown
  source coloring.
- **Structured formats in Text mode** (`TwinPanesCore`, `TextEditKit`): picked by
  `PreviewClassifier`'s `StructuredFormat` (JSON, XML, plist, YAML, TOML, CSV, TSV,
  `.properties`). Add tokenize-only entries for JSON and CSV/TSV (matching `XMLFormatter`,
  `YAMLTokenizer`, `TOMLTokenizer` and `PropertiesTokenizer`) behind a public
  `StructuredTokenizer.tokenize(_:format:)` entry point in `TwinPanesCore`. Quick View's
  behaviour does not change.
- **`SyntaxHighlighter`** (`TextEditKit`): replaces `MarkdownHighlighting` as one
  viewport-only renderer applying foreground rendering attributes via TextKit 2's
  `renderingAttributesValidator` and `StructuredSyntaxPalette` (already public in
  `WorkspaceKit`). Never sets storage attributes, so neither the text nor the bytes
  change.
  - Runs off the main actor on an immutable copy of the text, debounced, with revision
    checks dropping stale results.
  - **Shifts existing tokens across edits** while the debounced re-tokenize runs, so
    colors do not flash off on every keystroke.
  - **3 MiB coloring limit** for structured Text mode (matching Markdown's 3 MiB cap):
    above 3 MiB nothing is colored.

### D-d: Markdown preview reuses the tab's text view and manages WebKit lazily (`TextEditKit`)

`MarkdownModeViewController` hosts the tab's existing `TextModeViewController` view
beside `MarkdownPreviewView` in an `NSSplitView` whenever a Markdown file shows Split or
Preview. There is one text storage, one `TextByteMap` and one sync layer per tab, so
toggling Source, Split and Preview decodes nothing.

- **WebKit lifecycle:** `MarkdownPreviewView` (and its `WKWebView`) is created lazily
  only when the user enters **Split** or **Preview** — opening a `.md` file in the default
  Source layout creates no WebKit processes.
- Toggling `Source ↔ Split/Preview` within the same tab keeps the `WKWebView` alive
  (clearing cached decoded image buffers on hide) so `⇧⌘P` toggles are instant.
- Leaving the Markdown preview surface (switching to Hex, exceeding 3 MiB, or closing
  the tab) tears down `MarkdownPreviewView` immediately to release WebKit process
  footprint.

### D-e: always `Text | Hex` primary switcher, Markdown layout controls, `⇧⌘P` and Preview-only state (`EditorKit`, app)

- **Primary switcher:** always two-way **`Text | Hex`** (`⌃⌘T`, `⌃⌘H`) for every file
  type — no 3-way `Text | Hex | Markdown` switcher and no format-dependent primary mode
  labels (revising `#122` / `#130`). This scales uniformly across Markdown, JSON, CSV,
  TOML, YAML, XML and future format-specific views.
- **Markdown detection & layout control:** recognized Markdown files (`.md`, `.markdown`,
  `net.daringfireball.markdown`) open in **Text** mode with Markdown source highlighting
  and reveal a **`Source | Split | Preview`** segmented control **trailing-aligned** in
  the editor header, plus View › Markdown Layout › Source, Split, Preview
  (`editor.markdown.layout.source`, `.split`, `.preview`).
  - **Default layout is Source** so narrow dual-panel panes (~550 pt at 1120×700) stay
    readable until the user asks for the preview. In Split, source is on the leading side.
  - Above 3 MiB (or on over-long lines), the file stays in `Text | Hex` and the trailing
    `Source | Split | Preview` control is disabled with a tooltip explaining the limit
    (and hidden in Hex or the large-text viewer).
- **`⇧⌘P` (`editor.markdown.togglePreview`):** bound in `.item(.editor, part: "markdown")`
  scope, active only when a recognized Markdown file is focused in Text mode within the
  3 MiB limit — overriding the app-scope `⇧⌘P` preview-pane toggle (D59, §9) only there
  (non-Markdown Text files, Hex and Browser keep `⇧⌘P` for the trailing preview pane).
  From Source, the first `⇧⌘P` opens **Split**; from Split or Preview it returns to
  Source, remembering the last preview layout (Split vs Preview) per tab in memory.
- **Preview-only layout is read-only for the view:** hide the header's Encoding and Line
  Endings pop-ups; disable Text-editing commands (Text menu items, Go to Line, Undo and
  Redo) so edits never happen invisibly while source is hidden; the status line shows
  encoding, line endings and size without cursor Line/Column. Copy (`⌘C`) and Select All
  (`⌘A`) continue to work in the web view.
- **Restoration:** bump `EditorState` to **version 4**, adding optional `markdownLayout`
  and `markdownSplitFraction` (default `0.5`). Versions 1–3 decode cleanly (including v3
  states saved with `mode == "markdown"`, which restore as `.text`) and default to
  `source` / `0.5`.

### D-f: the preview (`TextEditKit`)

- **`MarkdownHTML`** turns the `swift-markdown` AST into HTML one top-level block at a
  time. Each block carries a stable id and a `data-line` attribute from its `SourceRange`.
  Text and attributes are escaped; heading ids are slugged as GitHub does so `#anchor`
  links work; code blocks are monospaced with a `language-` class and no syntax coloring
  (§9); task-list items render disabled checkboxes. Pure and unit-tested.
- **Raw HTML is omitted** (PLAN.md §4.10): `HTMLBlock` and `InlineHTML` nodes are dropped
  during HTML generation — no raw HTML, scripts, forms, frames or active content reach the
  page.
- **Depth-guard fallback:** if the iterative `cmark-gfm` pre-check exceeds 128 ancestors,
  the preview renders a clear notice ("Markdown nesting is too deep to preview — edit in
  Source mode") instead of a blank page, leaving source editing unaffected.
- **Hardened `WKWebView` configuration** (defense in depth):
  - `allowsContentJavaScript = false` (page scripts can never run).
  - Content Security Policy: `default-src 'none'; img-src tp-md:; style-src tp-md:;
    form-action 'none'` (no network, no `data:`, no `'unsafe-inline'`).
  - `websiteDataStore = .nonPersistent()`.
  - Navigation delegate cancels every navigation after the initial load and routes link
    clicks (D-g).
- **Stylesheet:** a bundled `TextEditKit` CSS resource served via `tp-md:` that follows
  `prefers-color-scheme` for Light and Dark Mode.
- **Live updates:** edits schedule a render after the debounce (start: 200 ms, tuned by
  step 0). Parsing and HTML generation run off the main actor on an immutable copy of the
  text, with at most one pending latest snapshot. The main actor diffs top-level block ids
  and patches only changed blocks via `callAsyncJavaScript` in `.defaultClient`; stale
  results are dropped. Full page load runs only on initial show or stylesheet reload.
- **Scroll sync (Split only):** the source's top visible line selects the preview block by
  `data-line`, interpolated within the block; preview scrolling reports back through a
  `WKScriptMessageHandler`. A one-shot echo guard stops feedback loops.

### D-g: images and links (`TextEditKit`, app)

- **Local images (`tp-md:` scheme handler):**
  - **Path confinement:** relative paths only, resolved canonically (`realpath` / symlink
    resolution) and strictly confined inside the **Markdown file's own parent folder**.
    Absolute paths, `..` traversal above the parent folder, symlinks resolving outside it,
    and unsupported schemes are rejected even when a broader grant (e.g. Home) exists.
  - **Formats & caps:** **raster-only**, validated off the main actor via
    `ImageIO`/`CGImageSource` (no SVG, no `data:` URIs). Enforce **8 MiB** per image,
    **64 megapixels** aggregate decoded pixels per preview (checked from image headers
    before full display), and reject undecodable files.
  - **Folder grants:** automatically reuse an existing `FolderGrants.scope(covering:)` for
    the document's parent folder when present (PLAN.md §5). When no grant covers the
    parent folder **and** the document contains relative image references, show an
    in-preview banner: `"Images next to this file need access to its folder"` with
    **Grant Access…**. The app injects the open-panel grant flow (since `EditorKit` cannot
    import `BrowserKit`'s `AccessRequest`) and persists any newly granted folder in
    `FolderGrants`. Security scopes stay active only while needed.
- **Placeholders:** remote images (`http`, `https`), `data:` URIs, SVGs, missing files,
  denied/ungranted local images, and images exceeding size/pixel/decode limits never
  block editing and render as inline placeholder boxes showing the alt text and the host
  or reason.
- **Links:**
  - `#anchor`: scrolls the preview to the matching heading id.
  - `http`, `https`, `mailto`: expose the destination URL in the link's hover tooltip
    (`title`), and open directly in the default app via `NSWorkspace` on click.
  - Relative regular-file links (e.g. `M9a.md`, `../AGENTS.md`): open in an editor tab in
    the **same panel** (focusing an already-open tab per `SessionRegistry`) whenever any
    `FolderGrants` grant covers the resolved target (allowing `../` within the grant) and
    it is a regular file (D14); otherwise report missing access in the status line.
  - Other schemes (`file:`, `javascript:`, etc.): do nothing.

### D-h: find and replace (`EditorKit`)

- **Source and Split:** M9a's text find and replace on the source; a match that scrolls
  the source scrolls the preview via scroll sync.
- **Preview:** the find bar searches the rendered page using `WKWebView.find` (find only:
  replace row hidden, `⌥⌘F` and Replace commands disabled, Whole Word and Regex hidden,
  Ignore Case supported, status reads `"Found"` or `"Not found"` since WebKit provides no
  match count).
- **Switching layout or mode** with the bar open keeps the find field's text and drops
  results and highlights, matching M9a.

## Commits

Each increment is verified alone against `AGENTS.md` ("Verifying"). Items shipped in
`#120`, `#122`, `#123` and `#129` are already on `main`; the sequence below covers the
remaining M9c work.

### Part A: the spike

- [ ] 0. **Spike** (not committed): D-a's sandbox checks and budget measurements on 1, 2
     and 3 MiB READMEs; results, confirmed cap and render debounce recorded in this file
     and reviewed before step 3.

### Part B: shared highlighter and structured Text mode

- [ ] 1. **Core: `StructuredTokenizer` and tokenize-only entries** (D-c): tokenize-only
     JSON and CSV/TSV; public `StructuredTokenizer.tokenize(_:format:)` unifying JSON,
     XML, plist, YAML, TOML, CSV, TSV and `.properties`. Quick View unchanged. Unit tests
     per format.
- [ ] 2. **TextEditKit, EditorKit: `SyntaxHighlighter` with token shifting and Text-mode
     coloring** (D-c): generalize `MarkdownHighlighting` into `SyntaxHighlighter`, shift
     tokens across edits during debounce, and color structured formats in Text mode up to
     3 MiB. Tests for token shifting, generation drops, 3 MiB cap and Text-mode coloring.

### Part C: the preview

- [ ] 3. **TextEditKit: `MarkdownHTML`** (D-b, D-f): top-level blocks with stable ids and
     `data-line`, text/attribute escaping, raw HTML omitted, GFM (tables, task lists,
     strikethrough, autolinks), GitHub heading slugs, depth-guard fallback, image and link
     rewriting. Unit tests per construct and security edge cases.
- [ ] 4. **TextEditKit: `MarkdownPreviewView`** (D-f): hardened `WKWebView`
     configuration, CSP, bundled `tp-md:` stylesheet resource (Light/Dark Mode),
     navigation policy and initial full render.

### Part D: layout, live updates, images, links and find

- [ ] 5. **TextEditKit, EditorKit, App: two-way `Text | Hex` switcher,
     `MarkdownModeViewController`, layout control, `⇧⌘P` and `EditorState` v4** (D-d,
     D-e): simplify the primary switcher back to `Text | Hex` everywhere (`#130`); surface
     `Source | Split | Preview` trailing-aligned in the header for Markdown files (default
     Source, disabled above 3 MiB), View › Markdown Layout, Markdown-scoped `⇧⌘P` override
     (first press opens Split; remembers Split vs Preview), lazy WebKit creation/teardown,
     Preview-only read-only state, and `EditorState` v4 restoration.
- [ ] 6. **TextEditKit: live updates** (D-f): debounce, off-main parse/HTML generation,
     stale-result drop, block-level DOM patching via `.defaultClient`
     `callAsyncJavaScript`; main-thread cost measured and recorded.
- [ ] 7. **TextEditKit: Split scroll sync** (D-f): `data-line` interpolation and
     `WKScriptMessageHandler` with one-shot echo guard.
- [ ] 8. **TextEditKit, App: local images, grants and placeholders** (D-g): `tp-md:`
     scheme handler, parent-folder canonical confinement, raster-only `ImageIO`
     validation, 8 MiB / 64 MP caps, `FolderGrants` reuse, grant banner and injected
     open-panel flow, remote/blocked/oversized placeholders.
- [ ] 9. **TextEditKit, EditorKit, App: link routing** (D-g): `#anchor` scroll, hover URL
     tooltips, `http`/`https`/`mailto` via `NSWorkspace`, same-panel relative file opening
     within covering `FolderGrants` grants, unsupported schemes ignored.
- [ ] 10. **EditorKit: find in Preview layout** (D-h): `WKWebView.find`, find-only bar
      state, `"Found"` / `"Not found"` status, layout/mode switch cleanup.

### Part E: proving it

- [ ] 11. **Smoke: Markdown preview and structured Text highlighting in the running app**:
      opening a `.md` file defaults to Source (no WebKit yet); `⇧⌘P` toggles to Split and
      remembers Preview vs Split while Text/Hex keep `⇧⌘P` for the trailing preview pane;
      typing into a 2–3 MiB README updates the preview within budget and stays under the
      stall gate; a single-block edit patches the DOM without reload and preserves scroll;
      layout and split fraction restore; sibling raster image loads with a grant, shows
      the banner without one, rejects `../` traversal, escaping symlinks, SVGs, `data:`
      URIs and oversized/over-pixel images as placeholders; remote image stays a
      placeholder with no network request; raw `<script>` and `<html>` are omitted; find
      and replace in Split, find in Preview; YAML and JSON colored in Text mode; saving
      leaves untouched bytes unchanged.
- [ ] 12. **Docs**: PLAN.md decisions (next free D numbers), §4.10 As built, §4.11
      (`⇧⌘P` in Markdown editor scope, View › Markdown Layout), §6 row, §9 deferrals
      (Quick View rendering Markdown, syntax coloring inside fenced code blocks, math and
      Mermaid diagrams, opt-in remote images); README; DEVELOPMENT.md (`TextEditKit`
      stylesheet resource); this file's status.

## Out of scope

- Loading remote images, and any entitlement change.
- Raw HTML rendering or an HTML sanitizer (raw HTML is omitted).
- SVG images and inline `data:` image URIs in the preview.
- Page JavaScript in the preview (math, Mermaid diagrams).
- Coloring inside fenced code blocks; general source-code highlighting stays deferred (§9).
- Quick View's Markdown preview (stays Quick Look, §9).
- Export to HTML or PDF, and printing.
- Editing in the preview.
- Markdown above the 3 MiB limit (opens in Text, or M9b's large-text viewer above 16 MiB).

## Review decisions

1. **D-b: parser** (decided 2026-11-30, shipped `#123`): `swift-markdown` (`0.7.1`) +
   `swift-cmark` (`0.9.0`), pinned in `TextEditKit` only, with 128-ancestor nesting cap.
2. **D-f: renderer** (decided 2026-11-30, `#120`): `WKWebView` with escaped generated HTML.
3. **D-e: switcher, layout control & default** (revised 2026-12-13): always two-way
   **`Text | Hex`** in the primary switcher across all file types (scaling uniformly to
   JSON, CSV, TOML, etc., superseding `#122`'s 3-way switch); Markdown files reveal a
   trailing `Source | Split | Preview` control in the header, defaulting to **Source** so
   dual-panel panes stay readable and WebKit stays lazy.
4. **D-g: remote images** (decided 2026-11-30, `#120`): blocked, shown as placeholders; no
   network entitlement.
5. **D-c: scope & structured highlighting** (revised 2026-12-13): keep AST-based
   `MarkdownSource`, include Text-mode structured highlighting up to 3 MiB, and shift
   tokens across edits in one shared `SyntaxHighlighter`.
6. **D-f: raw HTML** (revised 2026-12-13, matching `#120` / PLAN.md §4.10): omit
   `HTMLBlock` and `InlineHTML`, keeping JS-off + CSP as defense in depth.
7. **D-a: budgets & spike** (revised 2026-12-13, matching `#120`): 3 MiB source cap,
   8 MiB/image, 64 MP aggregate pixels, ≤ 1 s at 2 MiB, calibrated stall gate, ≤ 512 MiB
   combined footprint; validated by a throwaway step-0 sandbox spike before step 3.
8. **D-f: live updates & scroll sync** (decided 2026-12-13): `allowsContentJavaScript =
   false` with `.defaultClient` injected scripts for block-level DOM patching and
   bidirectional Split scroll sync.
9. **D-g: local images** (decided 2026-12-13): reuse existing `FolderGrants` automatically
   (banner only when ungranted and relative images exist, persisting new grants); strictly
   confine canonical paths to the document's parent folder; raster-only via `ImageIO` (no
   SVG, no `data:` URIs).
10. **D-g: links** (decided 2026-12-13): `#anchor` scrolls preview; `http`/`https`/`mailto`
    open directly via `NSWorkspace` with hover URL tooltips; relative regular-file links
    open in the same panel within any covering `FolderGrants` grant (including `../`).
11. **D-e: Preview-only layout & `⇧⌘P`** (decided 2026-12-13): Preview layout is read-only
    (hide header Encoding/Line Endings, disable Text-editing/Go to Line/Undo/Redo); `⇧⌘P`
    overrides only in Markdown scope, first press from Source opens Split, remembers Split
    vs Preview per tab; `EditorState` bumped to v4.
12. **D-h: find in Preview** (decided 2026-12-13): `WKWebView.find` (find only, `"Found"`
    / `"Not found"`), keeping Source/Split on M9a's text find/replace.
13. **D-d: WebKit lifecycle** (decided 2026-12-13): lazy creation on Split/Preview, kept
    alive across Source ↔ Split/Preview within the same tab (clearing image caches on
    hide), torn down on leaving Markdown preview (Hex, > 3 MiB, or closing the tab).

## Verification

- **Automated:** after every code commit, run the checks in `AGENTS.md` ("Verifying"),
  selective locally and full before pushing, on macOS 15, 26 and 27 through CI. Unit tests
  cover `StructuredTokenizer`, `SyntaxHighlighter` token shifting, `MarkdownHTML` (all GFM
  constructs, escaping, raw-HTML omission, depth fallback), `tp-md:` confinement and image
  caps, and `EditorState` v4 compatibility; the smoke test (step 11) proves the full flow
  in the sandboxed app.
- **By hand** (not automatable on CI): typing feel in a 2–3 MiB README in Split, preview
  appearance in Light and Dark Mode, external link hand-off, and the folder grant panel on
  a real folder.
