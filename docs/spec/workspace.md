# Workspace, Commands & Restoration

## Single Main Frame and Layout

Twin Panes embeds all browsing, viewing, and editing inside an AppKit-native main frame (`D7`; `MainWindow` default `1120 × 700`):

- **Regions:** Collapsible leading **Sidebar** (`⌃⌘S`), **Left Panel** and **Right Panel**, collapsible trailing **Preview Pane** (`⇧⌘P`), optional **Function-Key Bar** (`View › Show Function Keys`, hidden by default, `D51`), and the toolbar's per-window **Activity** button and popover for file operations (`D53`).
- **Two-panel invariant (`D45`):** Both panels always hold at least one tab. A panel's sole remaining browser tab cannot be closed or moved out (within the window, to another window, or to a new window); closing or moving any other last tab refills the panel with a browser tab at the opposite panel's location.
- **Tabs & per-panel status (`D45`, `D46`):** Each panel hosts a custom `TabBarView` (item icon, dirty dot, drag-to-reorder, drag-between-panels, and cross-window tab dragging) and a bottom `PanelStatusView` driven strictly by the selected tab in that panel. Moving a tab across windows or to a new window transfers its item instance, session, undo history, selection, grants, and last status text without calling `willClose()`.
- **Single Pane Mode (`⇧⌘↩`):** Expands the active item across the panel area; `View › Exit Single Pane Mode` or `Esc` restores the dual-panel split. Focusing an already-open file via `F4` exits Single Pane Mode and selects its tab.
- **Split ratio preservation (`D59`):** Toggling the sidebar or preview pane preserves the inner panel split ratio, restoring it once window width allows unless the user manually drags the divider.

## Panel Divider

The divider between the Left and Right panels is dragged with the mouse, or moved by three commands listed in the View menu and rebindable in **Settings › Shortcuts**:

| Command | ID | Default |
|---|---|---|
| Move Divider Left | `view.moveDividerLeft` | `⌃⌘←` |
| Move Divider Right | `view.moveDividerRight` | `⌃⌘→` |
| Restore 50/50 | `view.equalizePanels` | `⌃⌘=` |

Each move takes the divider 5 percentage points, and stops where dragging does: at the panels' minimum widths. Double-clicking the divider also restores 50/50. A move or restore is the user's choice of split, like a drag: it replaces a position a side pane pushed the divider from (`D59`) and is saved with window state. The three commands are disabled in Single Pane Mode.

While the divider is dragged, or moved by one of these commands or a double-click, a percentage for each side (`40% / 60%`) shows on the divider and goes away a second after resizing ends. It is never shown at rest or for resizes the user didn't make (a window resize, the sidebar or the preview pane). It takes no layout space and clicks pass through it. It is drawn on the window's chrome color, so it follows Light, Dark and the named themes.

## Window Chrome and Themes

- Under a named theme (`D82`), `MainWindow.theme` makes the title bar transparent and sets the window's background to the theme's Light or Dark chrome color (`EditorAppearance.chromeBackground(for:)`, the gutter background). Views that draw no surface of their own (toolbar, tab bars, path bars, pane headers, footers, function-key bar, editor headers, find bars and preview pane) show it.
- A view that paints its own surface fills with `NSView.chromeFill(orSystem:)`: the sidebar, the stream progress bar, the large-text banner, the Markdown grant banner, the `Scroll to End` button and the hovered scroller track. The file list, text editor and hex Data Inspector also give their scroll view their own content background (the alternating rows' base color or the editor background), which an always-visible scroll bar's track shows. The inspector takes the theme's editor background without the user's color override, because its labels keep system colors.
- Under a theme that restyles the panes (Indigo alone, `AppTheme.restylesPanes`), `BarStyle` also restyles footers and progress bars. A panel's footer (`PanelStatusView`, in Single Pane Mode too) sets the same text in the system monospaced font and the theme's secondary text color, under a `1 pt` hairline; long messages truncate at the tail before the trailing status, as under the other themes. The progress bars of file operations (in the Activity popover) and of streamed Insert from File and Paste fill a hairline-colored track with the orange accent (`ThemedProgressBar`); the streamed bar's strip is parted by the hairline too. Progress of unknown extent keeps AppKit's bar.
- Under a theme that restyles the panes (Indigo alone, `AppTheme.restylesPanes`), `KeycapStyle` draws the function-key bar as keycaps under a `1 pt` hairline: each key shown is a bordered cap on the elevated surface, its F-key in the indigo accent and its title in the condensed system font and the primary text color. The Copy command's cap (`Command.isAccented`) takes the orange accent for both and for its border, on whichever key it is bound to; a disabled cap dims its text and keeps the plain border. The default keys show whole at the minimum window width. When more bound keys outgrow the bar, the widest caps give up width first and truncate at the tail, with the whole label in a tool tip. The bar keeps its height.
- Control bezels, text fields, icons and labels otherwise keep system colors, which follow the window's Light or Dark appearance. Menus, sheets, dialogs, popovers and the Settings window are not themed, apart from the Activity popover's progress bars, which the main frame styles (`BarStyleShowing`).
- `System` leaves every surface as AppKit draws it.

## Pane Roles

Under every theme, each panel shows its role with a stripe: **Active** for the panel commands
act on, **Target** for the other, where copies and moves go. No header names the role in
words.

- A `2 pt` stripe lies along the panel's top edge, over the tab bar, so it takes no room: the theme's accent when active, and faded to `45%` opacity otherwise. `System` uses the macOS accent color. A theme with a second accent (Indigo: orange and indigo) draws the target's stripe in that.
- Stripes follow the active panel and a live theme or appearance switch, which keep focus. Single Pane Mode shows the zoomed item as Active and no Target.

A theme that restyles the panes (Indigo alone, `AppTheme.restylesPanes`, `D82`) also gives
each panel a path header in the system monospaced font:

- A browser's header is its [path bar](browser.md#path-bar-completion-and-navigation) (`PaneHeaderStyling`).
- Other items get a header row above their own controls, with a separator under it, holding the file's path (`WorkspaceItem.paneFile`, truncated at its start), or the title when they show no file. An item under that row is told so (`PaneHeaderAdapting`): [Quick View](browser.md#preview-pane-and-quick-view) then leaves the file name out of its control row. An editor's control row and the separator under it are as tall as a browser's column header (`ColumnHeader.height`), so the lines under them meet across the panels; a row that wraps onto more lines is taller.

The other themes keep their path bar's font and add no header row.

## Focus, Item Hosting, and Multi-Window Behavior

- **Focus routing (`D46`):** `MainWindow` tracks first responder changes so clicking or tabbing into a panel activates it without stealing focus from nested controls (Find bar, `PathField`). `Tab`/`⇧Tab` switches panels only in file-list scope.
- **Re-parentable items (`D7`):** Items implement `WorkspaceItem` (`canSave`, `isDirty`, `isSaving`, `closeGroupKey`, `restorableState`, `willClose()`) and move across slots without reloading state.
- **Independent main windows (`D8`):** `File › New Window` (`⌘N`) opens additional main windows, each owning a `MainFrameLayout` registered in `WorkspaceRegistry` and starting with a Browser tab on each side. Automatic system window tabbing is disabled (`NSWindow.allowsAutomaticWindowTabbing = false`, `tabbingMode = .disallowed`). Tabs can be dragged onto another window's `TabBarView` (unless the target window is in Single Pane Mode or the tab is a panel's sole remaining browser) or moved via `Window › Move Tab to New Window` (`window.moveTabToNewWindow`), which opens the moved tab in the new window's left panel and fills the right panel from the moved browser's folder (or the source window's folder for non-browser tabs). Cross-window moves keep the source window valid under the two-panel invariant (never emptying a panel or closing the window), clear Single Pane Mode if the moved item was zoomed in the source or destination, detach a moved following Quick View from its old source browser (and route its Edit action to the new window), and move focus into the destination window and tab. Opening an already-open file via default open paths (`Open…`, `Open Recent`, Browser `F4`/Enter, drop, Finder `Open With`, and Markdown relative links) focuses the existing tab across windows, preferring the target or active window when several views share that session. `File › New View of This Editor` (`editor.newView`) explicitly opens an additional `EditorItem` sharing the active editor's `EditorSession` (preserving mode), keeping edits, dirty state, save coordination, and undo shared; closing a non-final view does not prompt or close the session, while closing the last view follows the close workflow. `Window › Merge All Windows` (`window.mergeAll`, selector `mergeAllMainWindows(_:)`, enabled when more than one main window is open and none has an attached modal sheet) consolidates all windows into the frontmost main window via item reparenting (never AppKit's `mergeAllWindows:`): each source window's left tabs append to the target left panel, right tabs to its right panel, and bottom-drawer items to its drawer in `NSApp.orderedWindows` order (followed by any minimized or ordered-out main windows). Moved items keep their identity and status text without triggering `willClose()` or dirty-session prompts; following Quick Views stay linked to their source browsers when both move together and resolve their owning window dynamically on Edit. The target retains its own preview pane and selection, zoom is cleared on the target and sources, and emptied source windows close via `closeWithoutAsking()`. Shared text content storage across views is tracked in [#26](https://github.com/edudar-dev/twin-panes/issues/26).

## Command Registry and Responder Chain

`CommandRegistry` catalogs every user action with a stable `CommandID`, title, and AppKit `Selector` (`D21`):

- **Responder-chain dispatch:** Menu items and the F-key bar dispatch selectors through the AppKit responder chain and validate via `NSMenuItemValidation`.
- **Pre-menu key interception:** `MainWindow` intercepts key-down events (`performKeyEquivalent` / `sendEvent`, deduplicated) and resolves chords against `FocusChain` (`item part` -> `item` -> `mainFrame` -> `app`) before `NSMenu` handles static menu equivalents. This lets context-dependent keys (such as `F3` for Quick View in browser vs. Find Next in editor, `⇧⌘P` for toggling Markdown preview in `.item(.editor, part: "markdown")` vs. the trailing Preview Pane elsewhere, or `Tab` for panel switch vs. path completion vs. text insertion) coexist with text editing and Full Keyboard Access. While a modal sheet is presented, registry interception is bypassed.
- **Dynamic menu equivalents and user-editable key bindings (`D21`, `D83`):** Menu key equivalents refresh on focus changes, binding edits, and `menuNeedsUpdate(_:)`, showing the primary registered binding (Finder-compatible chords first, then `⌃⌘` chords, then F-keys). App-level settings (appearance, themes, editor display, and shortcuts) open via `Settings…` (`⌘,`, `app.settings`, `D81`, `D82`, `D83`). The **Settings › Shortcuts** tab lists user-configurable commands by readable name and context (`BindingScope.displayName`), supports live shortcut recording, removal, and per-command or full reset to defaults, persists diff overrides against stable `CommandID`s in `UserDefaults` (`KeyBindingPreferences`, key `commands.keyBindings.v1`), rejects text-unsafe chords (such as unmodified printable keys or unmodified navigation keys in text-capable scopes), detects overlapping-scope conflicts (`BindingScope.overlaps(with:)`) and standard AppKit main-menu shortcuts (`⌘H`, `⌥⌘H`, `⌘Z`, `⇧⌘Z`, `⌘C`, `⌘V`, `⌘A`, `⌘M` registered when `MenuBindingUpdater.attach(to:)` inspects the menu) and explains resolution or shadowing before saving, and updates menus and `FunctionKeyBar` live.
- **Follow (`view.follow`):** `View › Follow` toggles following of the focused editor tab ([editors](editors.md#following-a-file)) or Quick View tab ([browser](browser.md#preview-pane-and-quick-view)); it has no default key binding and is disabled outside Text mode.
- **Viewer zoom (`view.zoomIn`, `view.zoomOut`, `view.actualSize`):** `View › Zoom In` (`⌘+` primary, `⌘=` secondary without Shift), `View › Zoom Out` (`⌘-`), and `View › Actual Size` (`⌘0`) bind in `item.editor` and `item.quickView` scopes, dispatch through `ViewerZoomActions`, and enable only when a zoomable viewer or editor surface has focus (disabled on browsers, Quick Look previews, and placeholders).
- **Scoped default interactions (`D83`):** `F3` resolves by focus (`View` in `item.browser`, `Find Next` in `item.editor` with `⌘G` primary); `⌘L` (`Go to Offset…`) and `⌘F` / `⌥⌘F` (`Find…` / `Find and Replace…`) are scoped to `item.editor`, leaving them free in `item.browser`; `Tab` / `⇧Tab` (`Switch Panel`) are scoped strictly to `item.browser.fileList` so `PathField` completion, editor text insertion, and find-bar key-view navigation stay intact; `⌃O` remains unbound until the terminal drawer ([#30](https://github.com/edudar-dev/twin-panes/issues/30), [#31](https://github.com/edudar-dev/twin-panes/issues/31)) so Cocoa text views keep standard open-line editing. All of these defaults are user-rebindable in **Settings › Shortcuts**.

## Close Workflow and Quit Sequencing

`CloseCoordinator` provides a single close workflow across closing a tab, closing a window, and quitting (`applicationShouldTerminate(_:)` -> `.terminateLater`, `D29`):

1. Any closing item currently saving awaits `finishSaving()`.
2. Each dirty session about to lose its *last* open view across `WorkspaceRegistry.allItems` prompts once (Save / Discard / Cancel), one sheet at a time.
3. Cancelling any prompt aborts the entire close or quit; Save failures abort before closing.
4. Once approved, closing items receive `willClose()` to cancel searches, file watchers, and background indexers.

## State Restoration vs. Crash Recovery

- **AppKit window restoration (`D23`, `D47`):** AppKit honors macOS's "Close windows when
  quitting an app" setting and calls `MainWindowRestoration` once per saved main window.
  Each window keeps its own identifier across launches. Windows saved under the shared
  legacy identifier `mainWindow` receive fresh identifiers.
- **Workspace state:** Each window encodes its own `WindowState` (version 1). The left
  panel, right panel and optional bottom drawer each keep their ordered `ItemState`
  payloads and selected tab. The window also keeps its active panel, Single Pane Mode
  item, divider and sidebar/preview geometry. The drawer stays empty when absent.
  Transient tabs are omitted. Unknown kinds, newer item versions and unavailable files
  are skipped. A skipped selection falls back to the first surviving tab in that slot,
  and a skipped zoom clears. Empty panels get browser tabs. Browsers reopen saved paths
  with covering folder grants, ask for access when needed and fall back to the nearest
  existing ancestor for a missing folder.
- **Recovery before restoration (`D47`):** On launch (`applicationWillFinishLaunching`),
  `LaunchRecovery` sweeps `Application Support/Sessions/` and registers recovered sessions.
  Each saved editor tab resolves its bookmark and restores a separate view through
  `SessionRegistry.open`. Views of one file share the same session across all windows,
  including its recovered edits. After restoration, unclaimed sessions open once as
  dirty tabs in the frontmost window, even when AppKit reopens no windows.
- **Isolated verification runs:** `--smoke-test`, `--bench`, and `--smoke-child` runs use a disposable `VerificationHome` temporary directory, skip reading or writing user window restoration state, launch with `.accessory` activation policy (`TwinPanesApplication`), and keep windows one level below `.normal` (`D47`). Their main windows cut, copy and paste through a uniquely named pasteboard, released when the run ends, so the system clipboard is left alone; text fields and the Markdown preview's web view keep AppKit's own clipboard, and the runs don't copy from them.
