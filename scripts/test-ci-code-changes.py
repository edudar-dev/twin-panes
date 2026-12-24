#!/usr/bin/env python3
"""Regression tests for the CI decision to run the macOS jobs."""

import importlib.util
import os
import pathlib
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "ci_code_changes", pathlib.Path(__file__).with_name("ci-code-changes.py"))
ci = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ci)


class CodeChangeTests(unittest.TestCase):
    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        self.git("init", "-q", "-b", "main")
        self.base = self.commit("README.md")

    def git(self, *args: str) -> str:
        environment = dict(
            os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
            GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com",
            GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")
        return subprocess.run(
            ["git", "-C", str(self.root), *args], check=True, capture_output=True,
            text=True, env=environment).stdout.strip()

    def commit(self, path: str, text: str = "x") -> str:
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        self.git("add", path)
        self.git("commit", "-q", "-m", path)
        return self.git("rev-parse", "HEAD")

    def needs_build(self) -> bool:
        return ci.changes_code(self.root, self.base)

    def test_documentation_and_website_need_no_build(self) -> None:
        for path in ["docs/spec/a.md", "site/public/page.js", "AGENTS.md", "docs/é.md"]:
            self.commit(path)
        self.assertFalse(self.needs_build())

    def test_agent_instructions_and_templates_need_no_build(self) -> None:
        for path in [".agents/skills/verify/SKILL.md", ".claude/settings.json",
                     ".gemini/settings.json", ".github/PULL_REQUEST_TEMPLATE.md",
                     ".github/ISSUE_TEMPLATE/bug.yml"]:
            self.commit(path)
        self.assertFalse(self.needs_build())

    def test_other_paths_need_a_build(self) -> None:
        for path in ["TwinPanes/App.swift", "scripts/verify.sh", "TwinPanesKit/a.md",
                     ".github/workflows/ci.yml"]:
            with self.subTest(path=path):
                self.base = self.git("rev-parse", "HEAD")
                self.commit(path)
                self.assertTrue(self.needs_build())

    def test_code_followed_by_documentation_needs_a_build(self) -> None:
        self.commit("TwinPanes/App.swift")
        self.commit("docs/a.md")
        self.assertTrue(self.needs_build())

    def test_reverted_code_needs_a_build(self) -> None:
        self.commit("TwinPanes/App.swift")
        self.git("revert", "--no-edit", "HEAD")
        self.assertTrue(self.needs_build())

    def test_merge_counts_what_it_brings_in(self) -> None:
        self.git("switch", "-q", "-c", "topic")
        self.commit("TwinPanes/App.swift")
        self.git("switch", "-q", "main")
        self.git("merge", "-q", "--no-ff", "--no-edit", "topic")
        self.assertTrue(self.needs_build())

    def test_code_moved_into_documentation_needs_a_build(self) -> None:
        self.commit("TwinPanes/App.swift")
        self.base = self.commit("docs/a.md")
        self.git("mv", "TwinPanes/App.swift", "docs/App.swift")
        self.git("commit", "-q", "-m", "move")
        self.assertTrue(self.needs_build())

    def test_unknown_base_needs_a_build(self) -> None:
        self.commit("docs/a.md")
        for base in ["", "0" * 40]:
            with self.subTest(base=base):
                self.base = base
                self.assertTrue(self.needs_build())

    def test_base_outside_history_needs_a_build(self) -> None:
        self.git("switch", "-q", "-c", "other")
        self.base = self.commit("docs/other.md")
        self.git("switch", "-q", "main")
        self.commit("docs/a.md")
        self.assertTrue(self.needs_build())


if __name__ == "__main__":
    unittest.main()
