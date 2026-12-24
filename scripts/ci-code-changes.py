#!/usr/bin/env python3
"""Tell CI whether commits since a base change anything that needs the macOS jobs.

Prints `code=true` or `code=false` for `$GITHUB_OUTPUT`.
"""

import pathlib
import re
import subprocess
import sys

# Documentation, the website, agent instructions and GitHub templates.
NO_BUILD_PATHS = re.compile(
    r"^(docs/|site/|\.agents/|\.claude/|\.gemini/|\.github/ISSUE_TEMPLATE/"
    r"|\.github/PULL_REQUEST_TEMPLATE\.md$|[^/]+\.md$)")


def changes_code(root: pathlib.Path, base: str) -> bool:
    """Whether a commit after `base` changes more than the `NO_BUILD_PATHS`.

    Every commit on the first-parent line counts, so a change reverted later still does.
    True also when `base` is empty or not an ancestor of `HEAD`: with nothing to compare
    against, CI builds.
    """
    git = ["git", "-C", str(root), "-c", "core.quotePath=false"]
    if not base or subprocess.run(
        [*git, "merge-base", "--is-ancestor", base, "HEAD"], capture_output=True
    ).returncode != 0:
        return True
    # A merge counts as its change to the first parent, and a move as both its paths.
    paths = subprocess.run(
        [*git, "log", "--first-parent", "--diff-merges=first-parent", "--no-renames",
         "--name-only", "--format=", f"{base}..HEAD"],
        check=True, capture_output=True, text=True,
    ).stdout.splitlines()
    return any(path and not NO_BUILD_PATHS.match(path) for path in paths)


if __name__ == "__main__":
    base = sys.argv[1] if len(sys.argv) > 1 else ""
    print(f"code={str(changes_code(pathlib.Path.cwd(), base)).lower()}")
