# PLAN documentation restructuring

_Status: settled through design review (2026-12-08); the migration has not started.
Milestone completion and remaining work must be reconciled during migration. Runs after
the [way-of-work extraction](way-of-work.md), so it edits only the project part of
AGENTS.md and will be tracked as a GitHub parent issue with sub-issues (branch/PR
workflow) to dogfood the new issue-based planning rule._

## Context

[PLAN.md](../PLAN.md) is 153,790 bytes across 1,701 lines. It combines current
architecture, decisions, old proposals, implementation history, milestone scope and
deferred work. Milestones and their individual deliverables now also live in
[GitHub](https://github.com/edudar/twin-panes/milestones), including M13, M14 and M15.

Approximate allocation in the current file:

| Content | Size | Maintenance problem |
|---|---:|---|
| Architecture and component descriptions | 95 KB | Current behavior, proposals and chronological updates coexist |
| Decisions | 25 KB | Implementation details repeat architecture and milestone plans |
| Open questions and deferrals | 20 KB | Unresolved work, resolved items, experiments and coverage gaps coexist |
| Milestones | 9 KB | Scope and acceptance criteria duplicate GitHub |
| Testing | 5 KB | Overlaps AGENTS.md and DEVELOPMENT.md |

Splitting only into Architecture, Decisions and Deferrals would leave a large
architecture document and preserve conflicting descriptions. The migration should
establish one authoritative home for each fact and consolidate current contracts.

Examples requiring reconciliation include:

- §4.1 describes NSFilePresenter-based watching, whereas D36 records the vnode watcher
  that replaced it. `FileWatcher` uses a vnode `DispatchSource`.
- §4.1 and §4.2 describe journaled recovery without a clone, whereas D37 and the M3c
  implementation say narrowed sessions do not journal.
- D28 assigns undo to the tab, while D30 records its move into `EditorSession`.

## Proposed document boundaries

Paths below are proposed destinations, relative to the repository root. They should
become links only as the corresponding documents are created.

| Document | Owns | Source in PLAN |
|---|---|---|
| `docs/PLAN.md` | Goal, document map and GitHub links | §1 and navigation |
| `docs/architecture/README.md` | Constraints, system overview, module responsibilities and dependency graph | §3 and §4 overview |
| `docs/architecture/storage.md` | Byte access, cache, piece tree, backing generations, sessions, saves, recovery and outside changes | §4.1–4.3 and session lifecycle in §4 |
| `docs/architecture/editors.md` | Hex/text/large-text modes, encodings, selection, search/replace, inspector and view limits | §4.4–4.6 and §4.10 |
| `docs/architecture/browser.md` | Listings, live updates, navigation, completion, selection, operations, sidebar, previews and Quick View | §4.7 |
| `docs/architecture/workspace.md` | Panels, tabs, item hosting, focus, close workflow, restoration, command scopes and implemented multi-window behavior | §4.8, relevant §4.9 and §4.11 |
| `docs/architecture/sandbox.md` | Grants, bookmarks, scope lifetimes, volume capabilities and distribution boundaries | §5 |
| `docs/DECISIONS.md` | Stable decision IDs, rationale, alternatives and supersession | §2, shortened |
| `docs/DEFERRALS.md` | Unresolved design choices and their constraints, linked to tracking issues | Unresolved policy questions in §9 |
| `docs/MILESTONES.md` | Historical implementation-plan index and GitHub milestone links | Replacement for §6 |
| Existing `docs/DEVELOPMENT.md` | Build/test commands, CI, verification mechanics and test-harness behavior | Relevant §7 material; repeated policy is removed by the way-of-work adoption |
| Existing `AGENTS.md` | Documentation ownership map (the authority table below) | AGENTS's current documentation rules |
| Existing `docs/plans/` and `docs/reviews/` | Delivery history, implementation plans, experiments and review evidence | Retain existing records |

Saving and recovery belong beside storage and session ownership. Quick View belongs
beside browser classification and preview loading; its hosting links to workspace
architecture. Shared constraints live in the architecture overview and are referenced
from the subject documents.

Keep dependency rules authoritative in the architecture overview. DEVELOPMENT should
own source paths and practical navigation, linking to the dependency graph rather than
maintaining another detailed architectural inventory.

Move §4.12's icon design rationale into the relevant decision; keep artifact/source
locations in DEVELOPMENT and existing visual references in `docs/assets/`. Retain §8's
Hex Fiend reference with the engine decision, including its role as a design reference.
The sandbox document should link to [SANDBOX-SPIKE.md](../SANDBOX-SPIKE.md) for the
runbook and evidence instead of duplicating them.

## Authority and update rules

This table applies the shared documentation-ownership rules and becomes AGENTS.md's
ownership map.

| Kind of information | Authoritative home |
|---|---|
| Current contracts, ownership, concurrency, limits and failure behavior | Subject architecture document |
| Why a consequential choice was made | DECISIONS |
| Requested outcomes, acceptance criteria, priority, assignment and completion | GitHub issue/milestone |
| Reviewed implementation approach, commit sequence, experiments and delivery evidence | Implementation plan/review |
| Unresolved architectural choice and evidence needed to settle it | DEFERRALS, with a tracking issue |
| Shared working rules, including documentation ownership | WAY_OF_WORK |
| Project requirements, verification gates and this map | AGENTS |
| Commands, environment setup and verification mechanics | DEVELOPMENT |

Per the shared rules, architecture describes current behavior; future behavior stays
in issues. Accepted but unimplemented decisions are labelled as such.
Known limitations can appear beside the affected contract with an issue link, without
copying the issue's acceptance criteria or progress.

DECISIONS keeps existing IDs stable. Entries contain the choice, rationale, status,
supersession relationship where relevant, and links to current architecture and original
evidence. Do not create one file per existing decision.

For example, storage architecture explains how recovery currently works; D37 explains
why narrowed sessions do not journal; M3c retains the delivery and fault-injection
history; a GitHub issue owns proposed expansion of narrowed recovery.

## Completed implementation plans

Keep completed plans at their existing paths and frozen under the shared rules.
Moving them into an archive would create link churn without changing their authority.
New multi-part work is planned in GitHub issues, so `docs/plans/` holds historical
records and the remaining active proposals; the milestone index distinguishes them.

For each implemented subject:

1. Replace the global proposal and successive "As built" paragraphs with one coherent
   current description, checked against code and accepted decisions.
2. Extract unique contracts and constraints before removing their global history.
3. Keep rejected experiments, benchmark histories, commit checklists and one-time
   verification results in existing plans/reviews; link to them when useful.
4. Keep current architecture usable without requiring readers to reconstruct it from
   several frozen plans.

The maintainer identified milestones through M9a as complete, with M9b actively in
progress ([M9b.md](M9b.md) currently records Steps 1, 3, 4, 5, 6 and 7 done). Reconcile
actual code and delivery records when populating the index and architecture docs:
document M9b's implemented components as current state in `docs/architecture/editors.md`
with a pointer to the M9b plan/issue for remaining work, rather than prematurely calling
M9b complete or rewriting its history. Likewise, keep the proposed
[M7b rendering follow-up](M7b-rendering.md) distinct from the completed M7b delivery.

## Milestones and deferrals

MILESTONES should contain a compact historical plan index and links to GitHub milestones.
Future scope, acceptance criteria, issue order and progress stay in GitHub. Preserve
links to existing early implementation evidence where no individual plan exists.

Reconcile every §9 entry before removing it:

| Entry type | Destination |
|---|---|
| Actionable bug, performance problem or verification gap | Existing or new GitHub issue |
| Unresolved architectural choice | DEFERRALS, with a tracking issue |
| Intentional limitation or excluded feature | Architecture or DECISIONS |
| Resolved item or obsolete proposal | Existing historical record; remove from live backlog |
| Experiment or measurement history | Existing plan/review, linked from the relevant issue |

The feature-issue migration did not exhaust §9. Explicitly check structured-view
rendering stalls, M9a re-decoding gaps and editor-tab opening performance against the
current issue inventory before deleting their records. Reuse issues where scope matches.

Keep DEFERRALS small: question, current interim policy, evidence needed, affected
contract and tracking link. Issue status, scheduling and acceptance criteria remain in
GitHub. On resolution, record the decision and update architecture, then remove the
question from the live list.

## Migration sequence

This sequence is settled work, not performed by writing this document. Execute it after
[way-of-work.md](way-of-work.md) lands, tracked as a GitHub parent issue with sub-issues
on branches/PRs. Under the narrow mechanical-move exception in `WAY_OF_WORK.md`, a single
subject's move and removal from `PLAN.md` may exceed the normal 350/600-line cap when
keeping the move atomic is clearer to review (recorded in the parent issue).

1. **P1: establish ownership (docs-only).** Replace the ownership map in AGENTS with the
   table above and remove its instruction to append global "As built" notes. Precedence
   comes from the shared rules. Define `docs/architecture/README.md` as the design entry
   point. Keep `docs/MILESTONES.md` as a separate file for the historical index and
   GitHub milestone links.
2. **P1: account for deferred work (docs-only + GitHub review gate).** Audit every §9
   entry against existing GitHub issues, current policy, unresolved decisions or
   historical records. Present the full §9 mapping and draft text for any proposed new
   GitHub issues to the maintainer for approval **before** creating issues on GitHub.
   Check milestone completion against delivery evidence; do not drop unresolved work
   because a feature milestone has closed.
3. **P1: consolidate architecture (docs-only).** Migrate one subject at a time into
   `docs/architecture/{README,storage,editors,browser,workspace,sandbox}.md`. Resolve
   contradictory descriptions against code and accepted decisions, keeping rationale and
   evidence links. Document M9b's currently implemented components in `editors.md` with
   a pointer to remaining M9b work. Escalate actual unsettled behavior rather than
   deciding it as an editorial fix.
4. **P2: shorten decisions and roadmap (docs-only).** Preserve decision IDs and
   supersession in `docs/DECISIONS.md`, replace duplicated milestone scopes with
   `docs/MILESTONES.md`, populate `docs/DEFERRALS.md`, and reduce `docs/PLAN.md` to its
   entry-point role with a legacy section-to-document map so frozen plans' old section
   citations remain understandable without rewriting them.
5. **P2: update docs navigation (docs-only).** Update `README.md`, `docs/DEVELOPMENT.md`,
   `AGENTS.md` and cross-document links. (`TwinPanes.xcworkspace` already includes
   `group:docs`, so new files and folders under `docs/` appear in Xcode automatically.)
6. **P2: update active code/CI references (dedicated follow-up PR, full verification).**
   In a separate PR after the docs-only migration lands, update the 65+ existing
   `PLAN.md §...` references in Swift source files, tests, `Package.swift`, scripts and
   `.github/workflows/ci.yml` to point to the new architecture/decision documents, and
   run full verification (lint, build and tests).

## Acceptance and verification

- Every original PLAN section has an accounted-for destination or documented removal.
- Each current architectural contract has one authoritative description; proposal,
  delivery history and current behavior are clearly distinguished.
- All existing decision IDs remain discoverable; superseded decisions are explicit.
- No unresolved §9 item is lost, new GitHub issues are approved before creation, and
  GitHub scope/status is not duplicated locally.
- Frozen plans/reviews retain their paths and history under existing repository rules.
- New references use descriptive anchors; historical section references have a lookup.
- Relative links and Markdown anchors resolve, and navigation is usable from PLAN,
  AGENTS and DEVELOPMENT.
- Review the diff for accidental behavior decisions and lost sandbox, recovery,
  concurrency or performance constraints.

Steps 1–5 are strictly docs-only: check links, references and diff whitespace; builds
and application tests are unnecessary. Step 6 edits Swift/script/CI files and runs full
verification (lint, build and tests) in its own dedicated PR.
