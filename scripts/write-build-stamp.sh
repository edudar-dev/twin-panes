#!/bin/bash
# Writes Config/BuildStamp.xcconfig (gitignored), whose settings Config/Info.plist puts
# into the app so the About window can show them. Xcode runs no script for this: CI calls
# this before building, and the opt-in hooks in scripts/hooks call it with --commit-only.
# A value that cannot be determined is left unset and the About window omits its row.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-}
[[ -z "$mode" || "$mode" == --commit-only ]] || { echo "Usage: $0 [--commit-only]" >&2; exit 2; }

commit=$(git -C "$root" rev-parse --short=8 HEAD)
# CI checks out a detached HEAD, so prefer the ref GitHub names.
ref=${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-$(git -C "$root" symbolic-ref --short -q HEAD || true)}}
# Keep characters that xcconfig would expand or treat as a comment out of the file.
ref=$(printf '%s' "$ref" | tr -cd 'A-Za-z0-9._/+-')

{
    echo "TP_GIT_COMMIT = $commit"
    echo "TP_GIT_REF = $ref"
    # A hook runs long before the build, so it cannot know the tree state or build time.
    if [[ "$mode" != --commit-only ]]; then
        if git -C "$root" diff --quiet HEAD --; then dirty=0; else dirty=1; fi
        xcode=$(xcodebuild -version | awk '/^Xcode/ {print $2}')
        swift=$(xcrun swiftc --version 2>/dev/null |
            sed -n 's/.*Swift version \([0-9][0-9.]*\).*/\1/p' | head -n 1)
        echo "TP_GIT_DIRTY = $dirty"
        echo "TP_BUILD_DATE = $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "TP_TOOLCHAIN = Xcode $xcode${swift:+, Swift $swift}"
    fi
} > "$root/Config/BuildStamp.xcconfig"
