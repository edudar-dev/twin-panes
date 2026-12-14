# Shared way-of-work rules

Status: approved design record. Items 1 and 2 were completed in shared repository commits `31feb3b` and `8c3ecc9`, respectively; adoption and later items have not started. Active implementation and progress are tracked in issues. This document does not change the active rules in [AGENTS.md](../../AGENTS.md).
Runs before the [documentation restructuring](plan-documentation.md), which then edits
only the project part of AGENTS.md and dogfoods the new issue-based planning workflow.

## Goal

Extract working rules that apply across repositories into a dedicated private repository
(`github.com/edudar/way-of-work`). Keep project-specific requirements in each project's
`AGENTS.md`. Give each rule one authoritative home to prevent duplicated wording and
accidental discrepancies.

The shared repository also holds the canonical versions of cross-repository agent
definitions and skills, plus harness-specific adapters for Antigravity/Gemini, Claude
Code and Codex. Shared files are linked or rendered into each harness's user-level
configuration from one local checkout rather than copied or added as submodules to
project repositories.

Canonical `WAY_OF_WORK.md`, `agents/` prompt bodies and `skills/` must stay
harness-agnostic and never name harness-specific tools or commands (tool names and
mechanics vary across harnesses). Only the per-harness folders map tool lists, model
pins and harness-specific configuration.

Start with one shared `WAY_OF_WORK.md` rather than several policy modules. Split it
further only when actual reuse patterns justify the navigation and loading cost.

## Structure

```text
way-of-work/                        # Separate private repository (github.com/edudar/way-of-work)
├── WAY_OF_WORK.md                  # Authoritative shared working rules (harness-agnostic)
├── agents/                         # Canonical harness-agnostic agent prompt bodies
│   ├── implementer.md
│   └── reviewer.md
├── skills/                         # Canonical harness-agnostic cross-repository skills
│   ├── work-on-issue/
│   ├── setup-packaging-cli/
│   └── setup-site-cloudflare/
├── harnesses/                      # Harness-specific wrappers, tool mappings and model pins
│   ├── antigravity/                # Frontmatter/tool lists and subagent-models.md
│   ├── claude/                     # Frontmatter/tool lists and model settings
│   └── codex/                      # TOML agent configs and model/sandbox settings
├── scripts/                        # Idempotent setup script to symlink/render user configs
└── README.md                       # Setup, linking and update instructions

twin-panes/
├── AGENTS.md                       # Twin Panes-specific policy, verification gates and
│                                   # documentation ownership map (no private repo links)
└── docs/
    ├── DEVELOPMENT.md              # Commands and operational instructions
    └── ...                         # Design documents, per plan-documentation.md
```

Shared rules explain how work is done. Skills run a particular workflow and may amend
named shared rules for it. Project rules explain what this repository requires.
Development documentation explains how to run its tools.

## Content split

Several current sections mix general principles with project procedures. Extract
individual rules rather than moving those sections wholesale.

### Move to WAY_OF_WORK.md

- Task modes: implementation, read-only review, questions and documentation work.
- Scope discipline: avoid unrelated edits and report pre-existing issues separately.
- Handling uncertainty: clarify consequential ambiguity; choose plain implementations
  for minor choices within agreed behavior and report assumptions.
- Interface → tests → implementation; meaningful failing regressions; no committed stubs.
- One independently safe commit per bug, ordered so prerequisites land first.
- Planning in the issue tracker (the maintainer's direction, 2026-12-08): multi-part work
  is a parent issue with sub-issues; issues own requested outcomes, acceptance criteria,
  priority and progress. Plans are reviewed before implementation and deliver usable
  increments that permit real verification. Plan files in a repository are historical
  records, frozen once done. This replaces AGENTS.md's rule to save milestone plans as
  files, so it lands as a separate policy change after the mechanical extraction.
- End-to-end evidence appropriate to the product, beyond passing unit tests.
- Code design: readability, naming, responsibilities, dependency direction, restrained
  abstraction, explicit effects and errors, small interfaces, test design, useful
  comments and named constants. Preserve language and framework convention exceptions.
- Review severity, evidence requirements, findings format and separation of introduced
  issues from pre-existing issues.
- Verification principles: smallest relevant failing baseline, coverage of the complete
  logical task, result reuse, deterministic tests, cleanup and honest reporting.
- Performance principles: measure optimizations and avoid blocking interactive work.
- Commit quality, size preferences (250/350 per commit, 400/600 per PR), message style,
  explicit staging and history safety. A separate policy change adds a narrow exception
  allowing large mechanical moves or doc restructurings to exceed the line cap when
  keeping one subject's move and removal atomic is clearer to review, with maintainer or
  issue approval.
- Branch strategy and commit, push and merge authorization, including the default use of
  `main` (decided 2026-12-08: the same personal policy in every repository).
- Handoff requirements: changes, evidence, assumptions, deviations and unrelated issues.
- Documentation principles: update relevant documentation with behavior changes, protect
  private details and use concise prose.
- Documentation ownership (decided 2026-12-08): one authoritative home per fact, named
  by the repository's ownership map; link rather than paraphrase; current behavior in
  present tense, kept apart from proposals and history; explicit supersession; move
  text separately from changing policy.
- Precedence: the maintainer's current instruction, then explicit project overrides, then
  skill amendments for the workflow being run, then shared rules, then the approved
  plan or issue for the work it scopes, then design documents, then existing code.

Personal preferences, such as numerical commit limits and naming restrictions, can be
shared even though they are not universal engineering rules. Extraction should preserve
their meaning; any policy change should be identified and reviewed separately.

### Keep in Twin Panes AGENTS.md

- Project background links and required reading in the design documents and
  DEVELOPMENT.md.
- Approval triggers involving SwiftPM dependencies, entitlements, sandbox changes and
  behavior not settled in the design documents.
- The documentation ownership map: which document owns architecture, decisions,
  deferrals, milestones, development instructions and review evidence, and how to cite
  decisions. [plan-documentation.md](plan-documentation.md) defines its new contents.
- Running-app requirements: sandboxed `--smoke-test`, real layout and real files.
- Swift 6 concurrency, AppKit state, I/O queues, snapshots and drawing-cache constraints.
- Native frame and command architecture, appearance handling, and current accessibility
  and localization scope (D7, D19 and D21).
- File-size, row-count, memory and main-thread constraints from the architecture
  constraints (PLAN.md §3 today).
- Required verification gates, CI platforms, test frameworks (D22), architecture support,
  entitlement checks and sandboxed-worker restrictions.

### Keep operational details in DEVELOPMENT.md

Keep command syntax, flags, environment variables, logs, timeouts and troubleshooting
in DEVELOPMENT.md. AGENTS.md should select the required checks and link to their
instructions. Shared rules should describe the required evidence without naming
Twin Panes scripts or tools.

Adoption removes repeated working policy from DEVELOPMENT.md and from PLAN.md §7 (for
example, which checks run before a push). The documentation restructuring moves the
remaining technical content of §7; it does not reconcile policy.

### Agents and skills

Canonical in the shared repository: the `implementer` and `reviewer` prompt bodies and
the `work-on-issue`, `setup-packaging-cli` and `setup-site-cloudflare` skills. They
reference shared and project rules instead of restating them (`reviewer`'s fallback
findings format is such a copy and should go) and never name harness-specific tools or
commands. Harness-specific agent frontmatter, tool lists, Codex TOML definitions and
model pins (including Antigravity's `subagent-models.md`) live in `harnesses/` inside
the private shared repository. Retire `execute-plan` once issue-based planning lands.

Kept in the project: skills that run its tools, such as `verify`, which selects
`scripts/verify.sh` checks. Its pointer to AGENTS.md's "Verifying" section stays
correct only if the gates remain there; update it when the principles move. During
adoption, deduplicate `.claude/skills/verify` as a symlink to `.agents/skills/verify`.

## Distribution and loading

Install user-level global rules, skills and agents from one local checkout of the
private `github.com/edudar/way-of-work` repository. Do not add a `.way-of-work/`
submodule or vendored copy to Twin Panes or other project repositories: user-level
loading avoids empty-submodule failures in `git worktree` checkouts and offline
sandboxes, keeps public repositories free of links to a private repository, and lets
each harness auto-load the shared rules at session start.

| Option | Benefit | Cost |
|---|---|---|
| User-level symlinks + renderer (chosen) | Auto-loaded across harnesses, worktrees and sandboxes; no repo clutter or private submodule auth | Not pinned per repo in Git; applies only on configured machines |
| Pinned submodule | Explicit version and no authored copies | Empty in new worktrees/clones without init; blocks offline workers; PRs hide policy diff behind SHA |
| Mechanically updated snapshot | Ordinary checkouts contain the rules and show inline diffs | Needs an updater and guard against local edits |
| Remote link to latest branch | Minimal local setup | Network dependency and independently changing policy |

A small idempotent setup script in `way-of-work/scripts/` wires up all three harnesses:

- **Antigravity / Gemini (`~/.gemini/config/`):** symlink `WAY_OF_WORK.md` into global
  rules, symlink `skills/*` into `skills/`, link `harnesses/antigravity/subagent-models.md`
  into `rules/`, and render `agents/{implementer,reviewer}.md` from canonical prompt
  bodies + Antigravity frontmatter.
- **Claude Code (`~/.claude/`):** symlink `WAY_OF_WORK.md` to `CLAUDE.md`, symlink
  `skills/*` into `skills/`, and render `agents/{implementer,reviewer}.md` from canonical
  prompt bodies + Claude frontmatter.
- **Codex (`~/.codex/`):** symlink `WAY_OF_WORK.md` to `AGENTS.md`, symlink `skills/*`
  into `skills/`, and render `agents/{implementer,reviewer}.toml` from canonical prompt
  bodies + Codex TOML settings.

Keep root `TwinPanes/AGENTS.md` focused solely on Twin Panes-specific rules, verification
gates and the documentation ownership map. Do not link to the private `way-of-work`
repository and do not add a hard stop when `WAY_OF_WORK.md` is absent, so external
contributors and unconfigured environments still work cleanly. Keep existing
tool-specific repository entry points (`CLAUDE.md`, `.gemini/settings.json`) pointing
to the root `AGENTS.md`. In configured harnesses, user-level `WAY_OF_WORK.md` loads
automatically and explicit project rules in `AGENTS.md` take precedence over it.

## Keeping one authoritative home

1. Write each rule once. Local `AGENTS.md` adds project requirements or explicitly
   overrides a named shared rule; it does not paraphrase inherited policy.
2. Identify overrides and skill amendments by stable headings or rule names and explain
   why they exist.
3. Fix shared rules, canonical agent prompts and skills upstream in `way-of-work`. Never
   edit rendered harness agent files directly; rerun the setup script after upstream
   changes.
4. Keep canonical files strictly harness-agnostic (no harness-specific tool names or
   command syntax); isolate harness differences inside `way-of-work/harnesses/`.
5. Make exemptions explicit. For example, the docs-only exemption must take precedence
   over generic verification requirements.
6. Keep policy clarifications separate from mechanical extraction so behavior does not
   change accidentally while text moves.

## Settled decisions (2026-12-08)

- Repository: private `github.com/edudar/way-of-work`.
- Distribution: user-level symlinks and rendered harness agent files from one local
  checkout targeting Antigravity/Gemini, Claude Code and Codex; no submodule or vendored
  copy in project repos.
- Canonical hygiene: `WAY_OF_WORK.md`, `agents/` prompt bodies and `skills/` never name
  harness-specific tools or commands; harness configs and model pins live in `harnesses/`.
- Skills scope: move `work-on-issue`, `setup-packaging-cli` and `setup-site-cloudflare`
  into `way-of-work/`; retire `execute-plan` after issue-based planning lands;
  deduplicate Twin Panes's `verify` skill via symlink.
- Project entry point: `TwinPanes/AGENTS.md` stays self-contained for Twin Panes rules
  with no private repo link and no missing-`WAY_OF_WORK.md` hard stop.
- Policy changes (separate from mechanical extraction): issue-based planning, and a
  narrow maintainer/issue-approved exception to commit/PR line caps for atomic
  mechanical moves and doc restructurings.

## Adoption sequence

1. Create private `github.com/edudar/way-of-work` and commit the mechanical extraction
   of `WAY_OF_WORK.md`, preserving existing intent.
2. Land the separate policy-change commit in `WAY_OF_WORK.md` (issue-based planning and
   the narrow mechanical-move line-limit note).
3. Add canonical harness-agnostic `agents/` prompt bodies (`implementer`, `reviewer`),
   `skills/` (`work-on-issue`, `setup-packaging-cli`, `setup-site-cloudflare`),
   `harnesses/{antigravity,claude,codex}/` configs and the idempotent setup script; run
   the script to wire up `~/.gemini/config/`, `~/.claude/` and `~/.codex/`, and retire
   `execute-plan`.
4. Update `TwinPanes/AGENTS.md` to drop inherited shared rules while keeping Twin Panes
   policy, verification gates and the documentation ownership map (no private links or
   hard stop).
5. Remove repeated policy from `docs/DEVELOPMENT.md` and `docs/PLAN.md` §7, retaining
   operational and architectural content; deduplicate `.claude/skills/verify` as a
   symlink to `.agents/skills/verify`. Record the adopted structure as a decision.
6. Adopt the same structure in a second repository before introducing more shared files
   or language-specific profiles.

## Verification for adoption

- Account for every existing AGENTS.md rule: shared, project-specific, operational,
  explicitly overridden or deliberately changed.
- Run the setup script on this machine and confirm symlinks and rendered agent files
  resolve cleanly for Antigravity/Gemini, Claude Code and Codex.
- Confirm canonical `WAY_OF_WORK.md`, `agents/` and `skills/` name no harness-specific
  tools or commands, and restate no shared or project rule.
- Confirm `TwinPanes/AGENTS.md` has no private links, works cleanly without
  `WAY_OF_WORK.md`, and that `CLAUDE.md` and `.gemini/settings.json` still point to it.
- Confirm `.claude/skills/verify` symlinks to `.agents/skills/verify` and matches
  `scripts/verify.sh`.
- Check that every verification and authorization rule has one authoritative definition.
- Review documentation diffs for unintended policy changes. Documentation-only extraction
  does not require app builds or tests.
