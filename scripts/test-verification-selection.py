#!/usr/bin/env python3
"""Regression tests for conservative verification selection."""
import importlib.util
import pathlib
import os
import shutil
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("selection", pathlib.Path(__file__).with_name("verification-selection.py"))
selection = importlib.util.module_from_spec(spec)
spec.loader.exec_module(selection)


class SelectionTests(unittest.TestCase):
    def select(self, paths):
        dependencies = {
            "TwinPanesCore": [], "WorkspaceKit": ["TwinPanesCore"],
            "HexViewKit": ["WorkspaceKit", "TwinPanesCore"],
            "TextEditKit": ["WorkspaceKit", "TwinPanesCore"],
            "EditorKit": ["HexViewKit", "TextEditKit", "WorkspaceKit", "TwinPanesCore"],
            "BrowserKit": ["WorkspaceKit", "TwinPanesCore"], "SandboxProbe": [],
        }
        test_targets = {name + "Tests" for name in dependencies if name != "TextEditKit"}
        graph = dict(dependencies)
        graph.update({name: [name.removesuffix("Tests")] for name in test_targets})
        return selection.select(paths, graph, test_targets)

    def test_leaf_module(self):
        self.assertEqual(self.select(["TwinPanesKit/Sources/BrowserKit/View.swift"]),
                         ("BrowserKitTests", True, False))

    def test_core_includes_downstream(self):
        targets, app, full = self.select(["TwinPanesKit/Sources/TwinPanesCore/File.swift"])
        self.assertEqual(set(targets.split("|")), {"TwinPanesCoreTests", "WorkspaceKitTests", "HexViewKitTests", "EditorKitTests", "BrowserKitTests"})
        self.assertTrue(app)
        self.assertFalse(full)

    def test_test_only_change(self):
        self.assertEqual(self.select(["TwinPanesKit/Tests/HexViewKitTests/File.swift"]),
                         ("HexViewKitTests", False, False))

    def test_unknown_and_manifest_force_full(self):
        for path in ["new/file", "TwinPanesKit/Package.swift", "Config/App.entitlements", "scripts/verify.sh"]:
            with self.subTest(path=path):
                self.assertTrue(self.select([path])[2])

    def test_docs_need_no_checks(self):
        self.assertEqual(self.select(["docs/spec/storage.md"]), ("", False, False))

    def test_removed_tooling_falls_back_to_full(self):
        self.assertEqual(self.select(["Tools/CoverageReport/Sources/File.swift"]),
                         ("", False, True))

    def test_app_only_change(self):
        self.assertEqual(self.select(["TwinPanes/App.swift"]), ("", True, False))

    def test_runner_filters_and_rejects_zero_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            scripts = root / "scripts"
            scripts.mkdir()
            for name in ["verify.sh", "check-test-runs.sh", "run-with-timeout.pl"]:
                shutil.copy2(pathlib.Path(__file__).with_name(name), scripts / name)
            swift = root / "swift"
            swift.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$CALLS"\nif [[ "$*" == "build --show-bin-path"* ]]; then echo "$PWD"; exit; fi\nif [[ "$*" == "test list"* ]]; then echo "BrowserKitTests.a()"; echo "Missing.a()"; echo "Incomplete.a()"; echo "Incomplete2.b()"; exit; fi\necho "Test run started."\nif [[ "$*" == *Missing* ]]; then echo "Test run with 0 tests passed."; else echo "Test run with 1 test passed."; fi\n')
            swift.chmod(0o755)
            env = dict(os.environ, PATH=str(root) + ":" + os.environ["PATH"], CALLS=str(root / "calls"))
            for flag in ["--tests", "--tests-tsan"]:
                result = subprocess.run([str(scripts / "verify.sh"), flag, "BrowserKitTests"], env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("SELECTIVE:", result.stdout)
            result = subprocess.run([str(scripts / "verify.sh"), "--tests", "Missing"], env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("No Swift Testing tests executed", result.stderr)
            result = subprocess.run([str(scripts / "verify.sh"), "--tests", "Incomplete"], env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
            calls = (root / "calls").read_text()
            self.assertIn("--filter BrowserKitTests", calls)
            self.assertIn("--sanitize=thread", calls)

    def test_baseline_includes_committed_dirty_and_untracked_paths(self):
        with tempfile.TemporaryDirectory() as folder:
            def git(*args):
                return subprocess.check_output(["git", "-C", folder, *args], stderr=subprocess.DEVNULL)
            git("init")
            git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "--allow-empty", "-m", "baseline")
            base = git("rev-parse", "HEAD").decode().strip()
            path = pathlib.Path(folder) / "tracked.swift"
            path.touch()
            git("add", "tracked.swift")
            git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-m", "local")
            path.write_text("dirty")
            (pathlib.Path(folder) / "new.swift").touch()
            previous = os.getcwd()
            try:
                os.chdir(folder)
                self.assertEqual(set(selection.changed_paths(base)), {"tracked.swift", "new.swift"})
            finally:
                os.chdir(previous)


if __name__ == "__main__":
    unittest.main()
