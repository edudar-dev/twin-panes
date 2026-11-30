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
step_timeout=${VERIFY_STEP_TIMEOUT_SECONDS:-300}
[[ "$step_timeout" =~ ^[1-9][0-9]*$ ]] || {
    echo 'VERIFY_STEP_TIMEOUT_SECONDS must be a positive integer.' >&2
    exit 2
}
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
    if STEP_LOG="$log" perl -MPOSIX=setpgid -e '
        my $seconds = shift @ARGV;
        my $pid = fork();
        defined($pid) or die "fork: $!";
        if (!$pid) {
            setpgid(0, 0) == 0 or die "setpgid: $!";
            exec { $ARGV[0] } @ARGV;
            die "exec: $!";
        }
        sub stop_step {
            my ($status, $message) = @_;
            print STDERR "$message\n";
            kill "KILL", -$pid;
            waitpid($pid, 0);
            exit $status;
        }
        $SIG{ALRM} = sub { stop_step(124, "Step timed out after $seconds seconds") };
        $SIG{INT} = sub { stop_step(130, "Step interrupted") };
        $SIG{TERM} = sub { stop_step(143, "Step terminated") };
        alarm($seconds);
        waitpid($pid, 0);
        my $status = $?;
        alarm(0);
        exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);
    ' "$step_timeout" bash -c '"$@"' verify-step "$@" >"$log" 2>&1; then
        echo "PASS: $label"
    else
        local status=$?
        echo "FAIL: $label (exit $status; full log: $log)" >&2
        tail -n 40 "$log" >&2
        exit "$status"
    fi
}

check_tests() {
    "$@" || return $?
    scripts/check-test-runs.sh "$STEP_LOG"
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
    local log="$STEP_LOG"
    echo "Waiting for exclusive smoke-test access; log: $log"
    if perl -MFcntl=:flock -e '
        my $path = shift @ARGV;
        open(my $lock, ">>", $path) or die "open smoke lock: $!";
        flock($lock, LOCK_EX) or die "lock smoke test: $!";
        system { $ARGV[0] } @ARGV;
        my $status = $?;
        exit($status == -1 ? 127 : ($status & 127) ? 128 + ($status & 127) : $status >> 8);
    ' "$smoke_lock_directory/smoke.lock" \
        "$app/Contents/MacOS/Twin Panes" --smoke-test; then
        if grep -q 'SMOKE OK' "$log"; then
            return 0
        fi
        echo 'Smoke test exited successfully without SMOKE OK.'
    else
        local status=$?
        return "$status"
    fi
    return 1
}

export logs app smoke_lock_directory
export -f check_tests check_entitlements check_smoke

run_step lint swift format lint --strict --recursive TwinPanesKit TwinPanes Tools/CoverageReport
run_step package-tests check_tests \
    swift test --scratch-path "$logs/package-build" --parallel --package-path TwinPanesKit
run_step coverage-tool-tests check_tests \
    swift test --scratch-path "$logs/coverage-build" --package-path Tools/CoverageReport
run_step thread-sanitizer check_tests \
    swift test --scratch-path "$logs/tsan-build" --sanitize=thread --package-path TwinPanesKit &
tsan_pid=$!
run_step x86_64-build swift build --scratch-path "$logs/x86-build" --package-path TwinPanesKit \
    --triple x86_64-apple-macosx15.0 &
intel_pid=$!
run_step app-build xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$logs/DerivedData" build &
app_pid=$!

# Reap every branch before deciding whether the smoke test may run.
parallel_status=0
for pid in "$tsan_pid" "$intel_pid" "$app_pid"; do
    if wait "$pid"; then
        :
    else
        status=$?
        if [[ "$parallel_status" -eq 0 ]]; then parallel_status=$status; fi
    fi
done
[[ "$parallel_status" -eq 0 ]] || exit "$parallel_status"
# Always checking includes committed, staged, unstaged and untracked configuration changes.
run_step signed-entitlements check_entitlements
run_step smoke check_smoke
echo 'VERIFIED: All full coordinator checks passed on this host.'
