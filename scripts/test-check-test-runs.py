#!/usr/bin/env python3
"""Tests for the check that every Swift Testing process of a `swift test` run finished."""
import os
import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).with_name("check-test-runs.sh")
STARTED = "◇ Test run started.\n"
FINISHED = "✔ Test run with 3 tests in 1 suite passed after 0.135 seconds.\n"
LIST = "ATests.Suite/one()\nATests.Suite/two()\nBTests.topLevel()\nCTests.Suite/three()\n"
STUB = """#!/bin/bash
printf '%s\\n' "$*" >> "$CALLS"
case "$*" in
    "build --show-bin-path"*) echo "$BIN" ;;
    "test list --skip-build --disable-xctest"*) printf '%s' "$LIST" ;;
    "test list --skip-build"*) printf '%sDTests.Timing/testDraw\\n' "$LIST" ;;
    *) exit 64 ;;
esac
"""


class CheckTestRunsTests(unittest.TestCase):
    def check(self, log, *options, listing=LIST, bundles=("ATests", "BTests", "CTests")):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name in bundles:
                (root / "bin" / (name + ".xctest")).mkdir(parents=True)
            swift = root / "swift"
            swift.write_text(STUB)
            swift.chmod(0o755)
            (root / "test.log").write_text(log)
            env = dict(os.environ, PATH=str(root) + ":" + os.environ["PATH"],
                       BIN=str(root / "bin"), LIST=listing, CALLS=str(root / "calls"))
            result = subprocess.run([str(SCRIPT), str(root / "test.log"), *options],
                                    env=env, capture_output=True, text=True, timeout=30)
            calls = (root / "calls").read_text() if (root / "calls").exists() else ""
            return result, calls

    def assert_passes(self, log, *options, **kwargs):
        result, _ = self.check(log, *options, **kwargs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def assert_fails(self, log, *options, **kwargs):
        result, _ = self.check(log, *options, **kwargs)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("::error::", result.stdout)

    def test_every_process_finished(self):
        self.assert_passes((STARTED + FINISHED) * 3)

    def test_lost_start_line(self):
        self.assert_passes((STARTED + FINISHED) * 2 + FINISHED)

    def test_early_exit(self):
        self.assert_fails(STARTED + FINISHED + STARTED + STARTED + FINISHED)

    def test_early_exit_and_lost_start_line(self):
        self.assert_fails((STARTED + FINISHED) * 2)

    def test_nothing_ran(self):
        self.assert_fails("")

    def test_more_summaries_than_processes(self):
        self.assert_fails((STARTED + FINISHED) * 4)

    def test_filter_expects_only_matching_targets(self):
        self.assert_passes((STARTED + FINISHED) * 2, "--filter", "ATests|BTests")
        self.assert_fails(STARTED + FINISHED, "--filter", "ATests|BTests")

    def test_filter_also_matching_xctest_tests(self):
        # XCTest tests print no Swift Testing summary, so they start no expected run.
        self.assert_passes(STARTED + FINISHED, "--filter", "ATests|Timing")

    def test_filter_matching_nothing(self):
        self.assert_fails("", "--filter", "Missing")

    def test_one_bundle_for_all_targets_is_one_process(self):
        bundles = ("SomePackageTests",)
        self.assert_passes(STARTED + FINISHED, bundles=bundles)
        self.assert_passes(FINISHED, bundles=bundles)
        self.assert_fails(STARTED, bundles=bundles)

    def test_empty_listing(self):
        self.assert_fails(STARTED + FINISHED, listing="")

    def test_build_options_reach_swift_without_parallel(self):
        _, calls = self.check((STARTED + FINISHED) * 3, "--sanitize=thread", "--parallel",
                              "--scratch-path", "scratch", "--package-path", "package")
        options = "--sanitize=thread --scratch-path scratch --package-path package"
        self.assertEqual(calls.splitlines(), [
            "build --show-bin-path " + options,
            "test list --skip-build --disable-xctest " + options])


if __name__ == "__main__":
    unittest.main()
