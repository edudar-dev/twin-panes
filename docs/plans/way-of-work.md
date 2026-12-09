# Shared way-of-work rules

Status: proposed; extraction and adoption have not started. This document does not
change the active rules in [AGENTS.md](../../AGENTS.md).

## Goal

Extract working rules that apply across repositories into a dedicated repository.
Keep project-specific requirements in each project's `AGENTS.md`. Give each rule one
authoritative home to prevent duplicated wording and accidental discrepancies.

Start with one shared `WAY_OF_WORK.md` rather than several policy modules. Split it
further only when actual reuse patterns justify the navigation and loading cost.

## Proposed structure

```text
way-of-work/                   # Separate repository
├── WAY_OF_WORK.md              # Authoritative shared working rules
└── README.md                   # Adoption, versioning and update instructions

twin-panes/
├── AGENTS.md                   # Loads shared rules; adds Twin Panes policy
├── .way-of-work/               # Pinned checkout of the shared repository
└── docs/
    ├── DEVELOPMENT.md          # Commands and operational instructions
    └── PLAN.md                 # Architecture, decisions, constraints and history
```

Shared rules explain how work is done. Project rules explain what this repository
requires. Development documentation explains how to run its tools.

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
- Reviewed plans for multi-part work and usable increments that permit real verification.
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
- Handoff requirements: changes, evidence, assumptions, deviations and unrelated issues.
- Documentation principles: update relevant documentation with behavior changes, protect
  private details and use concise prose.

Personal preferences, such as numerical commit limits and naming restrictions, can be
shared even though they are not universal engineering rules. Extraction should preserve
their meaning; any policy change should be identified and reviewed separately.

### Keep in Twin Panes AGENTS.md

- Project background links and required reading in PLAN.md and DEVELOPMENT.md.
- Approval triggers involving SwiftPM dependencies, entitlements, sandbox changes and
  behavior not settled in PLAN.md.
- Plan and review destinations, milestone record lifecycle and decision references.
- Running-app requirements: sandboxed `--smoke-test`, real layout and real files.
- Swift 6 concurrency, AppKit state, I/O queues, snapshots and drawing-cache constraints.
- Native frame and command architecture, appearance handling, and current accessibility
  and localization scope (D7, D19 and D21).
- File-size, row-count, memory and main-thread constraints from PLAN.md §3.
- Required verification gates, CI platforms, test frameworks (D22), architecture support,
  entitlement checks and sandboxed-worker restrictions.
- Branch strategy and commit, push and merge authorization, unless these are deliberately
  adopted as the same personal policy across all repositories.
- Which project documents own architecture, development instructions, roadmap and
  deferred work; how to cite decisions and PLAN.md §9.

### Keep operational details in DEVELOPMENT.md

Keep command syntax, flags, environment variables, logs, timeouts and troubleshooting
in DEVELOPMENT.md. AGENTS.md should select the required checks and link to their
instructions. Shared rules should describe the required evidence without naming
Twin Panes scripts or tools.

PLAN.md should retain design decisions, constraints and history, and reference working
policy rather than repeat it. Reconcile existing repeated verification guidance during
adoption, especially differences between main-branch and development-branch gates.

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
2. Identify overrides by stable headings or rule names and explain why they exist.
3. Fix shared rules upstream. Do not edit the shared checkout independently per project.
4. Advance project pins through ordinary reviewed changes, with the shared policy diff
   visible to the reviewer.
5. Make exemptions explicit. For example, the docs-only exemption must take precedence
   over generic verification requirements.
6. Keep policy clarifications separate from mechanical extraction so behavior does not
   change accidentally while text moves.

## Decisions before adoption

- Confirm the shared repository's name and location, and the submodule distribution.
- Decide whether branch authorization and the default use of `main` are personal policy
  for every repository or a Twin Panes-specific workflow.
- Review the extracted wording and identify any intended policy changes explicitly.

## Proposed adoption sequence

1. Create and review WAY_OF_WORK.md in its own repository, preserving existing intent.
2. Add adoption and update instructions, then choose the initial shared commit.
3. Add the pinned dependency to Twin Panes and replace inherited text in AGENTS.md with
   the loading instruction, project requirements and explicit overrides.
4. Remove repeated policy from DEVELOPMENT.md and PLAN.md, retaining operational and
   architectural content. Record the adopted structure in PLAN.md.
5. Adopt the same structure in a second repository before introducing more shared files
   or language-specific profiles.

## Verification for adoption

- Account for every existing AGENTS.md rule: shared, project-specific, operational,
  explicitly overridden or deliberately changed.
- Check relative links and initialize the shared dependency from a fresh checkout.
- Confirm supported agent entry points lead to the root AGENTS.md and that readers
  actually load the shared file, including the missing-dependency path.
- Check that every verification and authorization rule has one authoritative definition.
- Review documentation diffs for unintended policy changes. Documentation-only extraction
  does not require app builds or tests.
