#!/bin/bash
# Coordinator verification. Worker restrictions remain in AGENTS.md.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
mode=${1:---full}
filter= tooling=1 app_checks=1
case "$mode" in
    --full) [[ $# -le 1 ]] || exit 2 ;;
    --app) [[ $# -eq 1 ]] || exit 2; tooling=0 ;;
    --tests|--tests-tsan) [[ $# -eq 2 && -n "$2" ]] || exit 2
        filter=$2; tooling=0; app_checks=0 ;;
    --affected) [[ $# -eq 2 ]] || exit 2
        selection=$(/usr/bin/python3 scripts/verification-selection.py "$2")
        filter=$(printf '%s\n' "$selection" | sed -n '1p')
        tooling=$(printf '%s\n' "$selection" | sed -n '2p')
        app_checks=$(printf '%s\n' "$selection" | sed -n '3p')
        if [[ $(printf '%s\n' "$selection" | sed -n '4p') == 1 ]]; then
            echo 'Unmapped or infrastructure changes: using full verification.'
            mode=--full
        fi ;;
    *) echo 'Usage: scripts/verify.sh [--full | --app | --tests REGEX | --tests-tsan REGEX | --affected BASE]' >&2; exit 2 ;;
esac
command -v perl >/dev/null || { echo "Perl is required for the smoke-test lock." >&2; exit 1; }
step_timeout=${VERIFY_STEP_TIMEOUT_SECONDS:-300}
[[ "$step_timeout" =~ ^[1-9][0-9]*$ ]] || {
    echo 'VERIFY_STEP_TIMEOUT_SECONDS must be a positive integer.' >&2
    exit 2
}
mkdir -p build/verification
# Persistent caches belong to this worktree. Serialize all verification modes so
# parallel sessions cannot mutate the same build products.
if [[ ${TWIN_PANES_VERIFY_LOCKED:-} != "$root" ]]; then
    exec perl -MFcntl=:flock,F_SETFD -e '
        my ($path, $seconds) = splice(@ARGV, 0, 2);
        open(my $lock, ">>", $path) or die "open build lock: $!";
        $SIG{ALRM} = sub { die "Timed out waiting for worktree verification lock\n" };
        alarm($seconds);
        flock($lock, LOCK_EX) or die "lock builds: $!";
        alarm(0);
        fcntl($lock, F_SETFD, 0) or die "inherit build lock: $!";
        $ENV{TWIN_PANES_VERIFY_LOCKED} = shift @ARGV;
        exec { $ARGV[0] } @ARGV;
        die "exec: $!";
    ' "$root/build/verification/build.lock" "$step_timeout" "$root" "$root/scripts/verify.sh" "$@"
fi
cache="$root/build/verification/cache"
logs=$(mktemp -d "$root/build/verification/run.XXXXXX")
echo "Verification logs: $logs"
mkdir -p "$logs/tmp" "$cache/ModuleCache"
export TMPDIR="$logs/tmp/"
export CLANG_MODULE_CACHE_PATH="$cache/ModuleCache"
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
    scripts/check-test-runs.sh "$STEP_LOG" || return $?
    grep -Eq 'Test run with [1-9][0-9]* tests?|Executed [1-9][0-9]* tests?' "$STEP_LOG" || {
        echo 'No Swift Testing tests executed.'; return 1;
    }
}

app="$cache/DerivedData/Build/Products/Debug/Twin Panes.app"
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

if [[ "$mode" != --full ]]; then
    if [[ "$mode" == --affected ]]; then
        run_step lint swift format lint --strict --recursive TwinPanesKit TwinPanes Tools/CoverageReport
    fi
    if [[ -n "$filter" ]]; then
        echo "Selected test filter: $filter"
        test_options=()
        scratch="$cache/package-build"
        if [[ "$mode" == --tests-tsan ]]; then
            test_options=(--sanitize=thread); scratch="$cache/tsan-build"
        fi
        run_step selected-tests check_tests swift test ${test_options[@]+"${test_options[@]}"} --scratch-path "$scratch" \
            --package-path TwinPanesKit --filter "$filter"
    fi
    if [[ "$tooling" == 1 ]]; then
        run_step coverage-tool-tests check_tests swift test --scratch-path "$cache/coverage-build" \
            --package-path Tools/CoverageReport
    fi
    if [[ "$app_checks" == 1 ]]; then
        run_step app-build xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes \
            -destination 'platform=macOS,arch=arm64' -derivedDataPath "$cache/DerivedData" build
        run_step signed-entitlements check_entitlements
        run_step smoke check_smoke
    fi
    echo 'SELECTIVE: Requested checks passed; full verification is still required before push.'
    exit 0
fi

run_step lint swift format lint --strict --recursive TwinPanesKit TwinPanes Tools/CoverageReport
run_step verification-selection-tests /usr/bin/python3 scripts/test-verification-selection.py
run_step package-tests check_tests \
    swift test --scratch-path "$cache/package-build" --parallel --package-path TwinPanesKit
run_step coverage-tool-tests check_tests \
    swift test --scratch-path "$cache/coverage-build" --package-path Tools/CoverageReport
run_step thread-sanitizer check_tests \
    swift test --scratch-path "$cache/tsan-build" --sanitize=thread --package-path TwinPanesKit &
tsan_pid=$!
run_step x86_64-build swift build --scratch-path "$cache/x86-build" --package-path TwinPanesKit \
    --triple x86_64-apple-macosx15.0 &
intel_pid=$!
run_step app-build xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$cache/DerivedData" build &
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
