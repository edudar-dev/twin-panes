#!/usr/bin/env python3
"""Select checks for all paths changed since an explicit Git baseline."""
import json
import subprocess
import sys


def select(paths, dependencies, test_targets):
    """Return downstream test targets, tool tests, app checks and full fallback."""
    affected, tests = set(), set()
    tooling = app = full = False
    for path in paths:
        parts = path.split("/")
        if path.startswith("TwinPanesKit/Sources/") and len(parts) > 3 and parts[2] in dependencies:
            affected.add(parts[2])
            app = True
        elif path.startswith("TwinPanesKit/Tests/") and len(parts) > 3 and parts[2] in test_targets:
            tests.add(parts[2])
        elif path.startswith("Tools/CoverageReport/") and not path.endswith("Package.swift"):
            tooling = True
        elif path.startswith("TwinPanes/"):
            app = True
        elif path.endswith(".md") and (path.startswith("docs/") or "/" not in path):
            continue
        else:
            full = True
    while True:
        expanded = affected | {name for name, deps in dependencies.items() if affected.intersection(deps)}
        if expanded == affected:
            break
        affected = expanded
    tests.update(affected.intersection(test_targets))
    return "|".join(sorted(tests)), tooling, app, full


def changed_paths(base):
    subprocess.run(["git", "rev-parse", "--verify", base + "^{commit}"], check=True, stdout=subprocess.DEVNULL)
    tracked = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z", base, "--"])
    untracked = subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard", "-z"])
    return (tracked + untracked).decode().strip("\0").split("\0") if tracked or untracked else []


if __name__ == "__main__":
    paths = changed_paths(sys.argv[1])
    manifest = json.loads(subprocess.check_output(
        ["swift", "package", "--package-path", "TwinPanesKit", "dump-package"], timeout=60))
    dependencies = {}
    for target in manifest["targets"]:
        dependencies[target["name"]] = [
            value[0] for dep in target["dependencies"] for kind, value in dep.items()
            if kind in ("byName", "target")]
    tests = {target["name"] for target in manifest["targets"] if target["type"] == "test"}
    selected, tooling, app, full = select(paths, dependencies, tests)
    print(selected)
    print(int(tooling))
    print(int(app))
    print(int(full))
