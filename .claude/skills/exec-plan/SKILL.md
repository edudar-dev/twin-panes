---
name: exec-plan
description: Execute a markdown plan's checklist sequentially, one fresh implementer subagent per item.
argument-hint: <path-to-plan.md>
disable-model-invocation: true
model: sonnet
effort: medium
allowed-tools: Read, Edit, Agent, Bash(git *)
disallowed-tools: Write
---

Plan file: $ARGUMENTS

You are an orchestrator. You never edit source files yourself; the only file you edit is the plan file.

Setup:
1. Read the plan. Identify (a) the shared context — everything above the checklist: goals, constraints, conventions, non-goals — and (b) the ordered `- [ ]` items.
2. Run `git status`. If the tree is dirty, stop and ask before continuing.

For each unchecked item, strictly one at a time, waiting for each to finish:
1. Spawn `implementer` with: the shared context copied word for word, the item text with any sub-bullets, the files it targets, and the NOTES from earlier items that touch the same files.
2. Read its result block.
   - BLOCKED or FAILED → stop and report the item, the reason, and its NOTES. Do not try a different approach on your own.
   - DONE → re-run VERIFY_CMD yourself and check only the exit status. Non-zero → treat as FAILED.
3. On success: change the item to `- [x]` in the plan, then `git add -A && git commit -m "plan: <short item title>"`.
4. Keep a running log of item → one-line outcome. Don't keep full worker output.

When finished or stopped: print the log and the next unchecked item.
