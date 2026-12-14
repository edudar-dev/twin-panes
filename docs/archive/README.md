# Historical Archive

> [!CAUTION]
> **Frozen, non-authoritative historical records.**
> Files under `docs/archive/plans/` and `docs/archive/reviews/` preserve completed milestone plans, design audits, and superseded proposals as historical evidence. They do **not** describe current contracts, active scope, or open work, and must not be edited.
>
> - Active design and behavior: [docs/spec/README.md](../spec/README.md) and [docs/DECISIONS.md](../DECISIONS.md)
> - Operational commands: [docs/DEVELOPMENT.md](../DEVELOPMENT.md)
> - Active roadmap, issues, and milestones: [GitHub issues](https://github.com/edudar-dev/twin-panes/issues) and [milestones](https://github.com/edudar-dev/twin-panes/milestones)

## Historical M0–M9a Index

| Milestone | Scope | Archived Plan | Archived Review |
|---|---|---|---|
| **M0** | Skeleton, main frame, command registry, boot-volume sandbox spike ([active runbook](../SANDBOX-SPIKE.md)) | — | [M2 review](reviews/M2.md) |
| **M1 / M1b** | Read-only hex viewer & basic folder browser | — | [M2 review](reviews/M2.md) |
| **M2** | Data inspector & 4 GB search | — | [M2 review](reviews/M2.md) |
| **M3a** | Overwrite editing & persistent piece tree | [M3a plan](plans/M3a.md) | [M3 review](reviews/M3.md) |
| **M3b** | Editor sessions & strategy A saving | [M3b plan](plans/M3b.md) | [M3 review](reviews/M3.md) |
| **M3c** | Crash-recovery journal, strategy B & vnode watcher | [M3c plan](plans/M3c.md) | [M3 review](reviews/M3.md) |
| **M4** | Async browser, 100k-row listing, FSEvents & row caching | [M4 plan](plans/M4.md) | [M4 review](reviews/M4.md) |
| **M5** | Dual panels, tabs, state restoration, sidebar & path completion | [M5 plan](plans/M5.md) | [M5 review](reviews/M5.md) |
| **M6** | Function-key bar, file operations queue, conflicts & undo | [M6 plan](plans/M6.md) | [M6 review](reviews/M6.md) |
| **M7** | Trailing preview pane, Quick View (`F3`/`⇧F3`) & opposite-panel `F4` | [M7 plan](plans/M7.md) | [M7 review](reviews/M7.md) |
| **M7b** | Structured Quick View (coloring, formatting, overrides) | [M7b plan](plans/M7b.md) | [M7b review](reviews/M7b.md) |
| **M8** | Insert/delete editing & length-changing saves | [M8 plan](plans/M8.md) | [M8 review](reviews/M8.md) |
| **M9a** | Text mode, encoding detection & find/replace | [M9a plan](plans/M9a.md) | [M9a text sync review](reviews/M9a-text-sync.md) |

## Other Archived Records

| Record | Category | File |
|---|---|---|
| **M9b** | Large-text viewer plan | [plans/M9b.md](plans/M9b.md) |
| **M9c** | Markdown mode plan (historical draft/revisions) | [plans/M9c.md](plans/M9c.md) |
| **M7b follow-up** | Proposed full-content structured viewer rendering | [plans/M7b-rendering.md](plans/M7b-rendering.md) |
| **Keyboard shortcuts** | Default bindings audit | [reviews/Shortcuts.md](reviews/Shortcuts.md) |
| **Smoke focus** | Isolated test-run focus-isolation fixes | [reviews/SmokeFocus.md](reviews/SmokeFocus.md) |
| **CI macOS 15** | Deterministic popover linger test fix | [reviews/CI-macOS15.md](reviews/CI-macOS15.md) |
| **Coverage report** | Initial Swift coverage tool plan (moved to Covane) | [plans/coverage-report.md](plans/coverage-report.md) |
| **Way of work** | Shared working-rules extraction record | [plans/way-of-work.md](plans/way-of-work.md) |
| **PLAN restructuring** | Pre-issue design record for separating docs | [plans/plan-documentation.md](plans/plan-documentation.md) |

## Legacy `PLAN.md` Section Lookup

Frozen plans and reviews under `docs/archive/` cite numbered sections of the retired `docs/PLAN.md`. Use this table to find their current authoritative homes:

| Retired `PLAN.md` Section | Current Destination |
|---|---|
| **§1** Goal | [README.md](../../README.md), [docs/spec/README.md](../spec/README.md) |
| **§2** Decisions (`D1`–`D77`) | [docs/DECISIONS.md](../DECISIONS.md) |
| **§3** Constraints & Swift 6 Concurrency | [docs/spec/README.md#system-constraints](../spec/README.md#system-constraints), [AGENTS.md](../../AGENTS.md#concurrency-ui-and-performance) |
| **§4** Architecture & Module Graph | [docs/spec/README.md#module-architecture-and-dependency-rules](../spec/README.md#module-architecture-and-dependency-rules) |
| **§4.1** File access (`ByteSource`, recovery clones, `FileWatcher`) | [docs/spec/storage.md](../spec/storage.md) |
| **§4.2** Edit model (`PieceTree`, `AddBuffer`, crash journal) | [docs/spec/storage.md](../spec/storage.md) |
| **§4.3** Saving (`Saver`, Strategy A / Strategy B) | [docs/spec/storage.md](../spec/storage.md) |
| **§4.4** Hex view (`HexView`) | [docs/spec/editors.md#hex-mode](../spec/editors.md#hex-mode) |
| **§4.5** Search (`Searcher`) | [docs/spec/editors.md#in-file-find-and-replace](../spec/editors.md#in-file-find-and-replace) |
| **§4.6** Data inspector | [docs/spec/editors.md#hex-mode](../spec/editors.md#hex-mode) |
| **§4.7** File manager (`BrowserKit`, preview pane, Quick View) | [docs/spec/browser.md](../spec/browser.md) |
| **§4.8** Single main frame (`MainFrameLayout`, restoration) | [docs/spec/workspace.md](../spec/workspace.md) |
| **§4.9** Multiple main windows & merging | [docs/spec/workspace.md#focus-item-hosting-and-multi-window-behavior](../spec/workspace.md#focus-item-hosting-and-multi-window-behavior), [#23](https://github.com/edudar-dev/twin-panes/issues/23), [#26](https://github.com/edudar-dev/twin-panes/issues/26) |
| **§4.10** Editor modes & in-file search | [docs/spec/editors.md](../spec/editors.md) |
| **§4.11** Commands & key bindings | [docs/spec/workspace.md#command-registry-and-responder-chain](../spec/workspace.md#command-registry-and-responder-chain), [#17](https://github.com/edudar-dev/twin-panes/issues/17) |
| **§4.12** App icon | [docs/DECISIONS.md](../DECISIONS.md) (`D24`), `TwinPanes/AppIcon.icon`, `docs/assets/` |
| **§5** Sandbox & distribution | [docs/spec/sandbox.md](../spec/sandbox.md), [docs/SANDBOX-SPIKE.md](../SANDBOX-SPIKE.md) |
| **§6** Milestones | [GitHub Milestones](https://github.com/edudar-dev/twin-panes/milestones) and the M0–M9a archive index above |
| **§7** Testing & CI | [docs/DEVELOPMENT.md](../DEVELOPMENT.md), [AGENTS.md](../../AGENTS.md#verifying), [docs/spec/workspace.md#state-restoration-vs-crash-recovery](../spec/workspace.md#state-restoration-vs-crash-recovery) |
| **§8** Reference (Hex Fiend) | [docs/DECISIONS.md](../DECISIONS.md) (`D5`) |
| **§9** Open & deferred questions | Audited in [#137](https://github.com/edudar-dev/twin-panes/issues/137); open items tracked in GitHub issues (#13–#151) |
