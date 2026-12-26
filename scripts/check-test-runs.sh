#!/bin/bash
# Fails unless every Swift Testing process of a `swift test` run finished.
#
# A test that stops the main run loop (posting an NSEvent at the front of the queue,
# clicking an alert's button) makes the test process exit with status 0 before its
# summary line; `swift test` then reports success with the rest of the run skipped.
# Each test process prints "Test run with N tests" last, passed or failed: one process
# per test target from Xcode 27, one for all of them with Xcode 16 and 26. The expected
# number comes from SwiftPM, not from the "Test run started" lines, which the log can lose.
#
# Give the options of the `swift test` run that wrote the log, such as --package-path.
set -euo pipefail

log=${1:?usage: check-test-runs.sh <swift test log> [swift test options]}
shift
options=()
filter=
while [ $# -gt 0 ]; do
    case "$1" in
        --filter) filter=${2:?--filter needs a value}; shift ;;
        --parallel) ;;
        *) options+=("$1") ;;
    esac
    shift
done

products=$(swift build --show-bin-path ${options[@]+"${options[@]}"})
if compgen -G "$products/*PackageTests.xctest" >/dev/null; then
    expected=1
else
    # SwiftPM starts a process only for the targets with tests the filter matches.
    # XCTest tests are left out of the listing: they print no such summary.
    listing=$(perl "$(dirname "$0")/run-with-timeout.pl" 120 \
        swift test list --skip-build --disable-xctest ${options[@]+"${options[@]}"})
    expected=$(printf '%s\n' "$listing" | { grep -E -- "$filter" || true; } |
        { grep -oE '^[A-Za-z0-9_]+\.' || true; } | sort -u | wc -l | tr -d ' ')
fi
finished=$(grep -cE 'Test run with [0-9]+ tests?' "$log" || true)

if [ "$expected" -eq 0 ] || [ "$finished" -ne "$expected" ]; then
    echo "::error::$finished Swift Testing runs finished, expected $expected; a test process may have ended early."
    exit 1
fi
echo "All $expected Swift Testing runs finished."
