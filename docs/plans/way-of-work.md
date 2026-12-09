# Shared way-of-work rules

Status: proposed; extraction and adoption have not started. This document does not
change the active rules in [AGENTS.md](../../AGENTS.md). Decisions recorded 2026-12-08
are marked below. Runs before the [documentation restructuring](plan-documentation.md),
which then edits only the project part of AGENTS.md.

## Goal

Extract working rules that apply across repositories into a dedicated repository.
Keep project-specific requirements in each project's `AGENTS.md`. Give each rule one
authoritative home to prevent duplicated wording and accidental discrepancies.

The shared repository also holds the canonical versions of cross-repository agent
definitions and skills (decided 2026-12-08). They are linked into the locations their
harnesses read rather than copied.

Start with one shared `WAY_OF_WORK.md` rather than several policy modules. Split it
further only when actual reuse patterns justify the navigation and loading cost.

## Proposed structure

```text
way-of-work/                   # Separate repository
├── WAY_OF_WORK.md              # Authoritative shared working rules
├── agents/                     # Canonical cross-repository agent definitions
├── skills/                     # Canonical cross-repository skills
└── README.md                   # Adoption, linking, versioning and update instructions

twin-panes/
├── AGENTS.md                   # Loads shared rules; adds Twin Panes policy and the
│                               # repository's documentation ownership map
├── .way-of-work/               # Pinned checkout of the shared repository
└── docs/
    ├── DEVELOPMENT.md          # Commands and operational instructions
    └── ...                     # Design documents, per plan-documentation.md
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
- Commit quality, size preferences, message style, explicit staging and history safety.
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

Canonical in the shared repository: the `implementer` and `reviewer` agents and the
`work-on-issue` skill. They reference shared and project rules instead of restating
them; `reviewer`'s fallback findings format is such a copy and should go.

Kept in the project: skills that run its tools, such as `verify`, which selects
`scripts/verify.sh` checks. Its pointer to AGENTS.md's "Verifying" section stays
correct only if the gates remain there; update it when the principles move.

## Distribution and loading

Use a Git submodule at `.way-of-work/`, pinned to a reviewed commit. Each repository
then records its exact policy version without maintaining another authored copy.
Updating the shared repository does not silently change an existing project checkout.
Cloning and setup must initialize the submodule.

Other options have different costs:

| Option | Benefit | Cost |
|---|---|---|
| Pinned submodule | Explicit version and no authored copies | Requires submodule setup |
| Mechanically updated snapshot | Ordinary checkouts contain the rules | Needs an updater and protection against local edits |
| Remote link to latest branch | Minimal local setup | Network dependency and independently changing policy |
| Symlink to sibling checkout | Convenient on one machine | Assumes a particular checkout layout |

Prefer the pinned submodule. Different pinned versions represent visible adoption lag,
rather than accidental divergence between independently edited copies.

User-level agents and skills are linked from one local checkout of the shared
repository, so they follow that checkout, not each project's pin. Because they
reference rules rather than restate them, the rules they apply still come from the
project's pinned copy; only their own workflow steps can differ between projects.

Root AGENTS.md must explicitly instruct readers to load the shared file. Do not rely
on a Markdown link alone as a portable include mechanism. Keep existing tool-specific
entry points pointing to the root AGENTS.md.

Proposed entry-point wording:

```markdown
# Working on Twin Panes

Read and follow [.way-of-work/WAY_OF_WORK.md](.way-of-work/WAY_OF_WORK.md)
before starting work. This file adds Twin Panes-specific requirements.

If the shared file is unavailable, report the missing setup before making changes.

Within repository guidance, explicit project overrides below take precedence
over the shared rules. Otherwise, the shared rules apply without restatement.
```

This is a repository-level inheritance convention; it does not override the agent's
higher-priority instructions or the maintainer's instructions for the current task.

## Keeping one authoritative home

1. Write each rule once. Local guidance adds project requirements or explicitly
   overrides a named shared rule; it does not paraphrase inherited policy.
2. Identify overrides and skill amendments by stable headings or rule names and explain
   why they exist.
3. Fix shared rules, agents and skills upstream. Do not edit the shared checkout or a
   linked copy independently per project.
4. Advance project pins through ordinary reviewed changes, with the shared policy diff
   visible to the reviewer.
5. Make exemptions explicit. For example, the docs-only exemption must take precedence
   over generic verification requirements.
6. Keep policy clarifications separate from mechanical extraction so behavior does not
   change accidentally while text moves.

## Decisions before adoption

- Confirm the shared repository's name and location, and the submodule distribution.
- Review the extracted wording and identify any intended policy changes explicitly.

## Proposed adoption sequence

1. Create and review WAY_OF_WORK.md in its own repository, preserving existing intent.
2. Move the canonical agents and skills into it, then replace their current copies with
   links. Remove restated rules from them.
3. Add adoption, linking and update instructions, then choose the initial shared commit.
4. Add the pinned dependency to Twin Panes and replace inherited text in AGENTS.md with
   the loading instruction, project requirements and explicit overrides.
5. Remove repeated policy from DEVELOPMENT.md and PLAN.md §7, retaining operational and
   architectural content, and update project skills that point at moved sections.
   Record the adopted structure as a decision.
6. Adopt the same structure in a second repository before introducing more shared files
   or language-specific profiles.

## Verification for adoption

- Account for every existing AGENTS.md rule: shared, project-specific, operational,
  explicitly overridden or deliberately changed.
- Check relative links and initialize the shared dependency from a fresh checkout.
- Confirm supported agent entry points lead to the root AGENTS.md and that readers
  actually load the shared file, including the missing-dependency path.
- Confirm linked agents and skills resolve and restate no shared or project rule.
- Check that every verification and authorization rule has one authoritative definition.
- Review documentation diffs for unintended policy changes. Documentation-only extraction
  does not require app builds or tests.
