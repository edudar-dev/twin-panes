#!/usr/bin/env python3
"""Regression tests for stopping everything a verification step started."""
import os
import pathlib
import signal
import subprocess
import sys
import unittest

RUNNER = str(pathlib.Path(__file__).with_name("run-with-timeout.pl"))
# Long enough for the step to start its helper, even on a busy machine.
STEP_TIMEOUT_SECONDS = 5
# Only reached when something survives; a stopped step closes its output at once.
SURVIVOR_WAIT_SECONDS = 30
HELPER_LIFETIME_SECONDS = 120
# Like swiftpm-testing-helper under `swift test`: a grandchild in its own process group.
STEP = f"""
import os, subprocess, time
helper = subprocess.Popen(["sleep", "{HELPER_LIFETIME_SECONDS}"], preexec_fn=os.setpgrp)
print(helper.pid, flush=True)
time.sleep({HELPER_LIFETIME_SECONDS})
"""


class RunWithTimeoutTests(unittest.TestCase):
    def start_step(self, seconds):
        runner = subprocess.Popen(
            ["/usr/bin/perl", RUNNER, str(seconds), "bash", "-c", '"$@"; true', "step",
             sys.executable, "-c", STEP],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.addCleanup(runner.stdout.close)
        self.addCleanup(runner.wait)
        self.addCleanup(runner.terminate)
        helper = int(runner.stdout.readline())
        return runner, helper

    def assert_nothing_survives(self, runner, helper, status):
        # The helper holds the output pipe, so end of file means it is gone.
        try:
            runner.communicate(timeout=SURVIVOR_WAIT_SECONDS)
        except subprocess.TimeoutExpired:
            os.kill(helper, signal.SIGKILL)
            self.fail("the step's helper outlived the runner")
        self.assertEqual(runner.returncode, status)

    def test_timeout_kills_a_helper_in_its_own_process_group(self):
        runner, helper = self.start_step(STEP_TIMEOUT_SECONDS)
        self.assert_nothing_survives(runner, helper, 124)

    def test_termination_kills_a_helper_in_its_own_process_group(self):
        runner, helper = self.start_step(HELPER_LIFETIME_SECONDS)
        runner.terminate()
        self.assert_nothing_survives(runner, helper, 143)


if __name__ == "__main__":
    unittest.main()
