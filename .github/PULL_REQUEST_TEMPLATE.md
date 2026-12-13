## Linked issue

Closes #

## Summary

<!-- Describe what changed and why. -->

## Verification

- [ ] `python3 scripts/check-docs.py`
- [ ] `swift format lint --strict --recursive TwinPanesKit TwinPanes` (if Swift files changed)
- [ ] Verification command run (`./scripts/verify.sh --affected <base>` / `./scripts/verify.sh --full` / docs-only) and outcome:
- [ ] UI / visual evidence attached (if UI behavior changed)

## Doc-sync

- [ ] Updated `docs/spec/*.md` / `docs/DECISIONS.md` / `docs/DEVELOPMENT.md` / `README.md` (or `docs/PLAN.md` prior to Phase 3) in this PR, or confirmed no doc/contract impact
- [ ] Left frozen `docs/archive/{plans,reviews}/` untouched
