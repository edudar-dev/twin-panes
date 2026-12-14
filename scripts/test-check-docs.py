#!/usr/bin/env python3
"""Unit tests for Twin Panes documentation and archive-freeze checks."""
from __future__ import annotations

import importlib.util
import os
import pathlib
import subprocess
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location("check_docs", pathlib.Path(__file__).with_name("check-docs.py"))
assert spec is not None and spec.loader is not None
check_docs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_docs)


class CheckDocsTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tempdir.cleanup)
        self.root = pathlib.Path(self.tempdir.name)
        (self.root / "docs" / "archive" / "plans").mkdir(parents=True)
        (self.root / "docs" / "archive" / "reviews").mkdir(parents=True)
        (self.root / "AGENTS.md").write_text(
            "# Working\n\nSee [README](README.md) and [Dev](docs/DEVELOPMENT.md#quiet-local-verification).\n",
            encoding="utf-8",
        )
        (self.root / "README.md").write_text("# Twin Panes\n\nSee [Spec](docs/spec/README.md).\n", encoding="utf-8")
        (self.root / "docs" / "DEVELOPMENT.md").write_text(
            "# Developing\n\n## Quiet local verification\n\nRun checks.\n",
            encoding="utf-8",
        )
        (self.root / "docs" / "spec").mkdir(parents=True)
        (self.root / "docs" / "spec" / "README.md").write_text(
            "# Architecture\n\nSee [Archive](../archive/README.md).\n",
            encoding="utf-8",
        )
        (self.root / "docs" / "archive" / "README.md").write_text(
            "# Archive\n\nHistorical `PLAN.md` section lookup.\n",
            encoding="utf-8",
        )

    def _init_git_repo(self) -> str:
        def git(*args: str) -> str:
            out = subprocess.check_output(["git", "-C", str(self.root), *args], stderr=subprocess.STDOUT)
            return out.decode().strip()

        git("init")
        git("config", "user.name", "Test")
        git("config", "user.email", "test@example.invalid")
        git("add", ".")
        git("commit", "-m", "initial")
        return git("rev-parse", "HEAD")

    def test_valid_baseline_passes(self) -> None:
        self.assertEqual(check_docs.run_checks(self.root), [])

    def test_broken_relative_link_and_root_escape_fail(self) -> None:
        (self.root / "README.md").write_text(
            "# Twin Panes\n\n[Missing](docs/NOPE.md)\n[Escape](../secret.md)\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 2)
        self.assertIn("broken link target 'docs/NOPE.md'", errors[0])
        self.assertIn("escapes repository root", errors[1])

    def test_anchor_resolution_and_code_ignoring(self) -> None:
        (self.root / "docs" / "DEVELOPMENT.md").write_text(
            "# Developing\n\n## Repeated\n\n## Repeated\n\n```markdown\n# Fake Heading\n[bad](missing.md)\n```\n",
            encoding="utf-8",
        )
        (self.root / "AGENTS.md").write_text(
            "# Working\n\n`[inline-ignored](nope.md)`\n"
            "[Second](docs/DEVELOPMENT.md#repeated-1)\n"
            "[Fake](docs/DEVELOPMENT.md#fake-heading)\n"
            "[Missing](docs/DEVELOPMENT.md#does-not-exist)\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 2)
        self.assertIn("#fake-heading", errors[0])
        self.assertIn("#does-not-exist", errors[1])

    def test_multiline_links_and_inline_fence_spans(self) -> None:
        (self.root / "README.md").write_text(
            "# Twin Panes\n\n"
            "![Wrapped\nmissing image](docs/assets/missing.png)\n\n"
            "[Wrapped\nvalid link](docs/DEVELOPMENT.md#quiet-local-verification)\n\n"
            "`[Wrapped\nignored](docs/NOPE.md)`\n\n"
            "```foo``` inline code\n"
            "``~ not a fence\n"
            "[After inline backticks](docs/ALSO_MISSING.md)\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 2)
        self.assertIn("README.md:4: broken link target 'docs/assets/missing.png'", errors[0])
        self.assertIn("README.md:14: broken link target 'docs/ALSO_MISSING.md'", errors[1])

    def test_retired_plans_dir_rejected(self) -> None:
        retired = self.root / "docs" / "plans"
        retired.mkdir(parents=True)
        (retired / "M10.md").write_text("# M10\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root)
        self.assertTrue(any("docs/plans/M10.md" in e for e in errors))

    def test_retired_plan_file_and_refs_rejected_outside_archive(self) -> None:
        (self.root / "docs" / "PLAN.md").write_text("# Retired Plan\n", encoding="utf-8")
        (self.root / "TwinPanes").mkdir(parents=True)
        (self.root / "TwinPanes" / "App.swift").write_text(
            "// See PLAN.md §4 for architecture.\n",
            encoding="utf-8",
        )
        (self.root / ".github" / "workflows").mkdir(parents=True)
        (self.root / ".github" / "workflows" / "ci.yml").write_text(
            "# PLAN.md 7: threaded reads\n",
            encoding="utf-8",
        )
        (self.root / "docs" / "archive" / "plans" / "M4.md").write_text(
            "# M4\n\nArchived ref to PLAN.md §4.7.\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertTrue(any("docs/PLAN.md: retired file" in e for e in errors))
        self.assertTrue(any("TwinPanes/App.swift:1: retired 'PLAN.md' reference" in e for e in errors))
        self.assertTrue(any(".github/workflows/ci.yml:1: retired 'PLAN.md' reference" in e for e in errors))
        self.assertFalse(any(e.startswith("docs/archive/") for e in errors))

    def test_retired_plan_refs_in_git_repo_and_exemptions(self) -> None:
        (self.root / ".gitignore").write_text("build/\n", encoding="utf-8")
        (self.root / "docs" / "archive" / "plans" / "M4.md").write_text(
            "# M4\n\nReferences PLAN.md.\n",
            encoding="utf-8",
        )
        (self.root / "scripts").mkdir(parents=True)
        (self.root / "scripts" / "test-check-docs.py").write_text(
            "# Fixture mentioning PLAN.md\n",
            encoding="utf-8",
        )
        base = self._init_git_repo()
        # Ignored build artifacts with PLAN.md do not trigger errors.
        (self.root / "build").mkdir()
        (self.root / "build" / "generated.h").write_text("/// PLAN.md §4\n", encoding="utf-8")
        self.assertEqual(check_docs.run_checks(self.root, base=base), [])

        # Untracked non-ignored files with PLAN.md are caught.
        (self.root / "NewFile.swift").write_text("/// Stale PLAN.md ref\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root, base=base)
        self.assertEqual(len(errors), 1)
        self.assertIn("NewFile.swift:1: retired 'PLAN.md' reference", errors[0])

    def test_non_git_root_inside_gitignored_parent_scans_files(self) -> None:
        (self.root / ".gitignore").write_text("build/\n", encoding="utf-8")
        self._init_git_repo()
        nested = self.root / "build" / "tmp-root"
        nested.mkdir(parents=True)
        (nested / "README.md").write_text("# Nested\n\nStale PLAN.md reference.\n", encoding="utf-8")
        errors = check_docs.run_checks(nested)
        self.assertEqual(errors, ["README.md:3: retired 'PLAN.md' reference outside docs/archive/"])

    def test_frozen_archive_allows_pure_rename_and_rejects_edits(self) -> None:
        plans_dir = self.root / "docs" / "plans"
        plans_dir.mkdir(parents=True)
        (plans_dir / "M4.md").write_text("# M4\n", encoding="utf-8")
        (self.root / "docs" / "archive" / "reviews" / "M2.md").write_text("# M2\n", encoding="utf-8")
        base = self._init_git_repo()

        subprocess.check_call(
            ["git", "-C", str(self.root), "mv", "docs/plans/M4.md", "docs/archive/plans/M4.md"],
            stdout=subprocess.DEVNULL,
        )
        (self.root / "docs" / "archive" / "README.md").write_text("# Archive\n\nUpdated index.\n", encoding="utf-8")
        self.assertEqual(check_docs.run_checks(self.root, base=base), [])

        # Modifying an existing frozen file fails unless explicitly allowed.
        (self.root / "docs" / "archive" / "reviews" / "M2.md").write_text("# M2 edited\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root, base=base)
        self.assertTrue(any("docs/archive/reviews/M2.md" in e for e in errors))
        self.assertEqual(check_docs.run_checks(self.root, base=base, allow_archive_edits=True), [])

        # Adding an untracked file under frozen archive fails.
        (self.root / "docs" / "archive" / "reviews" / "M2.md").write_text("# M2\n", encoding="utf-8")
        (self.root / "docs" / "archive" / "plans" / "sneaky.md").write_text("# Sneaky\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root, base=base)
        self.assertTrue(any("docs/archive/plans/sneaky.md" in e for e in errors))

    def test_frozen_archive_non_ascii_paths(self) -> None:
        plans_dir = self.root / "docs" / "plans"
        plans_dir.mkdir(parents=True)
        (plans_dir / "M9—draft.md").write_text("# M9\n", encoding="utf-8")
        base = self._init_git_repo()

        subprocess.check_call(
            ["git", "-C", str(self.root), "mv", "docs/plans/M9—draft.md", "docs/archive/plans/M9—draft.md"],
            stdout=subprocess.DEVNULL,
        )
        self.assertEqual(check_docs.run_checks(self.root, base=base), [])

        (self.root / "docs" / "archive" / "plans" / "M9—draft.md").write_text("# Edited\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root, base=base)
        self.assertTrue(any("docs/archive/plans/M9—draft.md" in e for e in errors))

        (self.root / "docs" / "archive" / "plans" / "new—untracked.md").write_text("# Untracked\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root, base=base)
        self.assertTrue(any("docs/archive/plans/new—untracked.md" in e for e in errors))

    def test_pull_request_merge_commit_resolves_first_parent(self) -> None:
        (self.root / "docs" / "archive" / "reviews" / "M2.md").write_text("# M2\n", encoding="utf-8")
        base = self._init_git_repo()
        subprocess.check_call(["git", "-C", str(self.root), "checkout", "-b", "feature"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        (self.root / "docs" / "archive" / "reviews" / "M2.md").write_text("# M2 tampered\n", encoding="utf-8")
        subprocess.check_call(["git", "-C", str(self.root), "commit", "-am", "tamper"], stdout=subprocess.DEVNULL)
        subprocess.check_call(["git", "-C", str(self.root), "checkout", "-"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.check_call(["git", "-C", str(self.root), "merge", "--no-ff", "feature", "-m", "merge"], stdout=subprocess.DEVNULL)
        self.assertNotEqual(subprocess.check_output(["git", "-C", str(self.root), "rev-parse", "HEAD"]).decode().strip(), base)
        with mock.patch.dict(os.environ, {"GITHUB_EVENT_NAME": "pull_request"}, clear=False):
            errors = check_docs.run_checks(self.root)
        self.assertTrue(any("docs/archive/reviews/M2.md" in e for e in errors))

    def test_legacy_github_url_rejected_in_active_docs_and_templates(self) -> None:
        (self.root / "README.md").write_text(
            "# Twin Panes\n\nSee https://github.com/edudar/twin-panes/issues.\n",
            encoding="utf-8",
        )
        templates = self.root / ".github" / "ISSUE_TEMPLATE"
        templates.mkdir(parents=True)
        (templates / "task.yml").write_text("url: https://github.com/edudar/twin-panes\n", encoding="utf-8")
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 2)
        self.assertTrue(all("github.com/edudar/twin-panes" in e for e in errors))

    def test_spec_drift_markers(self) -> None:
        spec_dir = self.root / "docs" / "spec"
        spec_dir.mkdir(parents=True, exist_ok=True)
        (spec_dir / "storage.md").write_text(
            "# Storage\n\n"
            "- As built (M3c): old phrasing.\n"
            "- To come in M10: future phrasing.\n"
            "- TODO: unlinked todo.\n"
            "- TODO (#140): linked todo.\n"
            "- TODO: see https://github.com/edudar-dev/twin-panes/issues/141.\n"
            "- `TODO` in inline code is ignored.\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 3)
        self.assertIn("As built", errors[0])
        self.assertIn("To come in M", errors[1])
        self.assertIn("unlinked TODO", errors[2])

    def test_decisions_table_validation(self) -> None:
        (self.root / "docs" / "DECISIONS.md").write_text(
            "# Decisions\n\n"
            "| ID | Choice | Status |\n"
            "|---|---|---|\n"
            "| D1 | Use AppKit | Active |\n"
            "| D2 | Old choice | Superseded by D1 |\n"
            "| D3 | Future choice | Accepted (unimplemented — #145) |\n"
            "| D61 | `Pretty \\| Text \\| Hex` | Active |\n"
            "| D62 | `Escaped backslash \\\\` | Superseded by D61 |\n",
            encoding="utf-8",
        )
        self.assertEqual(check_docs.run_checks(self.root), [])

        (self.root / "docs" / "DECISIONS.md").write_text(
            "# Decisions\n\n"
            "| ID | Choice | Status |\n"
            "|---|---|---|\n"
            "| D1 | First | Active |\n"
            "| D1 | Duplicate | Active |\n"
            "| D2 | Missing target | Superseded by D99 |\n"
            "| D3 | Self | Superseded by D3 |\n"
            "| D4 | Bad status | Pending |\n"
            "| D5 | Unlinked accepted | Accepted (unimplemented) |\n",
            encoding="utf-8",
        )
        errors = check_docs.run_checks(self.root)
        self.assertEqual(len(errors), 5)
        self.assertTrue(any("duplicate decision ID D1" in e for e in errors))
        self.assertTrue(any("unknown target 'D99'" in e for e in errors))
        self.assertTrue(any("cannot supersede itself" in e for e in errors))
        self.assertTrue(any("D4 has invalid Status" in e for e in errors))
        self.assertTrue(any("D5 has invalid Status" in e for e in errors))

    def test_decisions_heading_validation(self) -> None:
        (self.root / "docs" / "DECISIONS.md").write_text(
            "# Decisions\n\n"
            "### D10: Build order\n\n"
            "- **Status:** Active\n\n"
            "### D11: Old undo owner\n\n"
            "- **Status:** Superseded by [D10](#d10-build-order)\n",
            encoding="utf-8",
        )
        self.assertEqual(check_docs.run_checks(self.root), [])

    def test_real_repo_cli_passes(self) -> None:
        repo_root = pathlib.Path(__file__).resolve().parent.parent
        result = subprocess.run(
            ["/usr/bin/python3", str(repo_root / "scripts" / "check-docs.py")],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Docs check passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
