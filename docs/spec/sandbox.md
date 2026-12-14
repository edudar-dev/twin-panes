# App Sandbox, Bookmarks & Volume Capabilities

## Sandbox Entitlements and Bookmarks

Every build enables App Sandbox (`D3`) with `com.apple.security.files.user-selected.read-write`, `com.apple.security.files.bookmarks.app-scope`, and `com.apple.security.network.client` in `Config/TwinPanes.entitlements`. `network.client` is required by macOS App Sandbox for `WKWebView` WebContent/GPU XPC services to launch (and supports future remote-storage/update work); Markdown preview enforces zero outbound network traffic via Content Security Policy (`default-src 'none'; img-src tp-md:; style-src tp-md:; form-action 'none'`), `allowsContentJavaScript = false`, a `.nonPersistent()` data store, navigation blocking, and rewriting remote images to inline placeholders (`D78`). Release builds use bundle identifier `io.github.edudar.twinpanes` while Debug builds use `io.github.edudar.twinpanes.dev` (`D11`), giving Debug runs a separate sandbox container and preferences domain.

- **Persisted grants and recents:** `BookmarkStore` and `FolderGrants` persist granted folders and recent files (`RecentFiles`, `WindowState`, `SessionManifest`) as app-scoped security-scoped bookmarks. Sidebar Favorites remain plain paths in `UserDefaults` and obtain access through covering `FolderGrants` (`D48`).
- **Stale and lost bookmarks (`D42`):** Bookmarks resolve with `[.withSecurityScope, .withoutUI, .withoutMounting]` and canonical path matching. A stale bookmark that still resolves is immediately refreshed while its scope is active (notably after Strategy A saves replace the target file's inode). Bookmarks that fail to resolve remain recorded as lost grants with their last known path; `AccessRequest` pre-targets prompts to the whole external volume, the user's home folder, or the lost grant's path, and missing recent files offer a locate flow.

## Security-Scope Lifetimes

`SecurityScope` wraps `startAccessingSecurityScopedResource` / `stopAccessingSecurityScopedResource` in a reference-counted token held by the owner performing work rather than tied solely to UI views:

- `EditorSession` retains `scope` for its open file (plus `earlierScopes` when `Save As…` moves to a new file while pieces still read the original).
- `BrowserItem` retains a single covering `SecurityScope` token while navigating within one grant so folder transitions avoid repeated sandbox calls.
- `QuickViewItem` and `PreviewPaneViewController` retain scopes across background metadata and structured/hex loads until the work completes.
- `FileOperationQueue` operations retain source and destination folder scopes until completion or cancellation, independent of whether the originating browser tab closes.
- Bookmarks for recents, state restoration, and session manifests are created while access is active. Opening a file inside an already-granted folder reuses the covering folder grant.

## Boot-Volume Capability Policy

Measured boot-volume APFS capabilities (`../SANDBOX-SPIKE.md`) establish the active save and recovery policy:

| Volume & Grant | Strategy A (`itemReplacementDirectory` + `replaceItemAt`) | Sibling Staging | Strategy B (`SaveJournal` in-place) | Crash-Recovery Clone |
|---|---|---|---|---|
| Boot APFS, file-only grant (`st_nlink == 1`) | Succeeds; preserves mode, xattrs, tags, creation date; replaces inode | Fails (`EPERM`) | Available fallback | Succeeds in container (`Application Support/Sessions/`) |
| Boot APFS, folder grant (`st_nlink == 1`) | Succeeds; preserves mode, xattrs, tags, creation date; replaces inode | Succeeds | Available fallback | Succeeds in container |
| Boot APFS, hard-linked (`st_nlink > 1`) | Fails in sandbox (`NSCocoaErrorDomain 513`) | N/A | Required; preserves hard link & inode | Succeeds in container |
| TCC folders (`Desktop`/`Documents`/`Downloads`) & iCloud Drive | Succeeds once granted; evicted (`SF_DATALESS`) files download on read | Succeeds (folder grant) / fails (file grant) | Available fallback | Succeeds in container |

- External volumes (APFS, HFS+, exFAT) and network shares (SMB, AFP, NFS, WebDAV, SFTP) have not yet been spike-qualified ([#33](https://github.com/edudar-dev/twin-panes/issues/33)); non-clone volumes currently run in narrowed non-journaled mode (`D37`).
- TCC-protected folders (`Desktop`, `Documents`, `Downloads`, iCloud Drive) still require user grants even with a home-folder grant; `~/.Trash` listing requires Full Disk Access.

## Unmount Handling and Distribution

- **Volume disappearance:** Unmounting or unplugging a volume mid-read, mid-save, or mid-operation surfaces as an error on the affected session or operation (preserving any existing session journal for recovery) and navigates affected browser tabs to their nearest existing ancestor (`D40`), without crashing or hanging.
- **Signing & distribution (`D3`):** Local builds are development-signed and CI uses ad-hoc signing (`Sign to Run Locally`). Future Direct vs. App Store build configurations and distribution choices are deferred to [#28](https://github.com/edudar-dev/twin-panes/issues/28) and [#33](https://github.com/edudar-dev/twin-panes/issues/33).
