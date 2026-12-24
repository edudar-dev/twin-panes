#!/bin/bash
# Builds a Release copy stamped with the current commit and installs it, replacing the
# previous copy, in /Applications or the folder given as the argument.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
[[ $# -le 1 ]] || { echo "Usage: $0 [install-folder]" >&2; exit 2; }
destination=$(cd "${1:-/Applications}" && pwd)
installed="$destination/Twin Panes.app"

# Replacing a running app can break it, and quitting it could lose unsaved edits.
require_not_running() {
    if ps -axww -o comm= | grep -Fx "$installed/Contents/MacOS/Twin Panes" >/dev/null; then
        echo "Quit $installed and run this again." >&2
        exit 1
    fi
}

require_not_running
"$root/scripts/write-build-stamp.sh" --commit-only

log="$root/build/install-build.log"
mkdir -p "$root/build"
step=
spinner=
staging=
spin() {
    local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) frame
    while true; do
        for frame in "${frames[@]}"; do
            printf '\r\033[36m%s\033[0m %s' "$frame" "$step"
            sleep 0.1
        done
    done
}
# On a terminal, animates in front of the step's label until the step finishes.
start_step() {
    step=$1
    [[ -t 1 ]] || return 0
    printf '\033[?25l'
    spin &
    spinner=$!
}
# Ends the current step, leaving the given mark in the given ANSI color before its label.
finish_step() {
    [[ -n "$step" ]] || return 0
    if [[ -n "$spinner" ]]; then
        kill "$spinner" 2>/dev/null || true
        wait "$spinner" 2>/dev/null || true
        spinner=
        printf '\r\033[1;%sm%s\033[0m %s\033[K\033[?25h\n' "$2" "$1" "$step"
    else
        printf '%s %s\n' "$1" "$step"
    fi
    step=
}
step_done() { finish_step ✓ 32; }
step_failed() { finish_step ✗ 31; }
trap 'step_failed; rm -rf "$staging"' EXIT

# The build takes minutes and logs too much to show.
echo "Build log: $log"
start_step "Building Release"
if ! xcodebuild -project "$root/TwinPanes.xcodeproj" -scheme TwinPanes -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$root/build/DerivedData" \
    build >"$log" 2>&1; then
    step_failed
    grep -E 'error:' "$log" | head -n 20 >&2 || tail -n 20 "$log" >&2
    echo "Build failed. Full log: $log" >&2
    exit 1
fi
step_done

require_not_running
start_step "Installing $installed"
# Copy next to the old app first, so a failed copy leaves it in place.
staging=$(mktemp -d "$destination/.twin-panes-install.XXXXXX")
ditto "$root/build/DerivedData/Build/Products/Release/Twin Panes.app" "$staging/Twin Panes.app"
codesign --verify --strict "$staging/Twin Panes.app"
rm -rf "$installed"
mv "$staging/Twin Panes.app" "$installed"
# An incremental build keeps the bundle folder's old date, and macOS keeps showing the
# cached icon until that date changes.
touch "$installed"
step_done
