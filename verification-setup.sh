#!/bin/bash
# Install from the Twin Panes repository root; does not run verification.
set -euo pipefail
[[ -f AGENTS.md && -f TwinPanes.xcodeproj/project.pbxproj && -x scripts/check-test-runs.sh ]] || {
    echo 'Run this installer from the Twin Panes repository root.' >&2
    exit 1
}
for path in scripts/verify.sh .agents/skills/verify/SKILL.md; do
    if [[ -e "$path" || -L "$path" ]]; then
        echo "Refusing to overwrite $path; review or remove it first." >&2
        exit 1
    fi
done
mkdir -p scripts .agents/skills/verify
cat > scripts/verify.sh <<'VERIFY'
#!/bin/bash
# Full coordinator verification. Worker restrictions remain in AGENTS.md.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
if [[ $# -ne 0 ]]; then
    echo 'Usage: scripts/verify.sh (full coordinator verification; see AGENTS.md for workers)' >&2
    exit 2
fi
command -v perl >/dev/null || { echo "Perl is required for the smoke-test lock." >&2; exit 1; }
mkdir -p build/verification
logs=$(mktemp -d "$root/build/verification/run.XXXXXX")
echo "Verification logs: $logs"
mkdir -p "$logs/tmp" "$logs/ModuleCache"
export TMPDIR="$logs/tmp/"
export CLANG_MODULE_CACHE_PATH="$logs/ModuleCache"
# A per-user lock also covers runs in different worktrees. Never remove the lock file:
# flock waiters must keep using the same inode.
smoke_lock_directory="/tmp/twin-panes-verification-$UID"
(umask 077; mkdir -p "$smoke_lock_directory")
[[ -O "$smoke_lock_directory" && ! -L "$smoke_lock_directory" ]] || {
    echo "Unsafe smoke lock directory: $smoke_lock_directory" >&2
    exit 1
}

run_step() {
    local label=$1
    shift
    local log="$logs/$label.log"
    if "$@" >"$log" 2>&1; then
        echo "PASS: $label"
    else
        local status=$?
        echo "FAIL: $label (exit $status; full log: $log)" >&2
        tail -n 40 "$log" >&2
        exit "$status"
    fi
}

check_tests() {
    local log=$1
    shift
    # Keep runner output separate so completion validation reads the original log.
    if "$@" >"$log" 2>&1; then
        scripts/check-test-runs.sh "$log"
    else
        local status=$?
        tail -n 40 "$log"
        return "$status"
    fi
}

app="$logs/DerivedData/Build/Products/Debug/Twin Panes.app"
check_entitlements() {
    local plist="$logs/entitlements.plist"
    codesign -d --entitlements :- "$app" >"$plist" || return $?
    local key
    for key in app-sandbox files.user-selected.read-write files.bookmarks.app-scope; do
        grep -q "com.apple.security.$key" "$plist" || {
            echo "Missing signed entitlement: $key"
            return 1
        }
    done
}

check_smoke() {
    local log="$logs/smoke-output.log"
    echo "Waiting for exclusive smoke-test access; log: $log"
    if perl -MFcntl=:flock -e '
        my $path = shift @ARGV;
        open(my $lock, ">>", $path) or die "open smoke lock: $!";
        flock($lock, LOCK_EX) or die "lock smoke test: $!";
        system { $ARGV[0] } @ARGV;
        my $status = $?;
        exit($status == -1 ? 127 : ($status & 127) ? 128 + ($status & 127) : $status >> 8);
    ' "$smoke_lock_directory/smoke.lock" \
        "$app/Contents/MacOS/Twin Panes" --smoke-test >"$log" 2>&1; then
        if grep -q 'SMOKE OK' "$log"; then
            return 0
        fi
        echo 'Smoke test exited successfully without SMOKE OK.'
    else
        local status=$?
        tail -n 40 "$log"
        return "$status"
    fi
    tail -n 40 "$log"
    return 1
}

run_step lint swift format lint --strict --recursive TwinPanesKit TwinPanes Tools/CoverageReport
run_step package-tests check_tests "$logs/package-tests-output.log" \
    swift test --scratch-path "$logs/package-build" --parallel --package-path TwinPanesKit
run_step coverage-tool-tests check_tests "$logs/coverage-tool-tests-output.log" \
    swift test --scratch-path "$logs/coverage-build" --package-path Tools/CoverageReport
run_step thread-sanitizer check_tests "$logs/thread-sanitizer-output.log" \
    swift test --scratch-path "$logs/tsan-build" --sanitize=thread --package-path TwinPanesKit
run_step x86_64-build swift build --scratch-path "$logs/x86-build" --package-path TwinPanesKit \
    --triple x86_64-apple-macosx15.0
run_step app-build xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$logs/DerivedData" build
# Always checking includes committed, staged, unstaged and untracked configuration changes.
run_step signed-entitlements check_entitlements
run_step smoke check_smoke
echo 'VERIFIED: All full coordinator checks passed on this host.'
VERIFY
chmod +x scripts/verify.sh
cat > .agents/skills/verify/SKILL.md <<'SKILL'
---
name: verify
description: Run Twin Panes verification with concise output and retained failure logs.
---
Read AGENTS.md's Verifying section first; it is the single source of requirements.
Do not edit source, commit, push, or change agent settings during verification.

For the full coordinator checks, run `./scripts/verify.sh` from the repository.
Use a tool timeout sufficient for the suite. If the tool yields an active session,
wait for its completion before reporting a result. Do not launch a duplicate run.
The wrapper saves separate logs under the gitignored `build/verification/` folder,
prints a PASS line per check, and stops with a failure tail and log path on error.
Read additional relevant log lines only when that tail cannot explain the failure.

Concurrent sessions get unique SwiftPM scratch directories, Xcode derived data,
temporary directories, module caches and logs. Real-app smoke runs queue behind
one per-user lock, including across worktrees; builds and tests can overlap.
Perl (with its core Fcntl module) is required for that automatically released lock.
Use separate worktrees when tasks change source concurrently: build isolation
cannot make a shared, changing checkout into a stable verification snapshot.
These separate builds use more disk and may increase CPU and memory contention.
Keep each run directory until its results are reviewed; remove it when no longer needed.

A sandboxed worker must follow AGENTS.md's reduced workflow instead, including
explicit test-target filters, local caches, disabled SwiftPM sandbox and a tool
timeout for each command. Save logs and validate every Swift Testing run with
`scripts/check-test-runs.sh`. Never report reduced checks as full verification.

Report the checks actually completed and any skipped or blocked checks, briefly.
A successful wrapper run verifies this host only; CI covers macOS 15, 26 and 27.
Reuse successful results only under AGENTS.md's unchanged-change rule. Docs-only
changes need no suite. No automatic Stop hooks: they would rerun expensive checks
and defeat that reuse rule.
SKILL
printf '%s\n' 'Installed scripts/verify.sh and .agents/skills/verify/SKILL.md.' \
    'Existing AGENTS.md, CLAUDE.md and agent configurations were preserved.' \
    'Run ./scripts/verify.sh for full coordinator verification when AGENTS.md requires it.'
