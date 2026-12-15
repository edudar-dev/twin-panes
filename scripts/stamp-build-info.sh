#!/bin/bash
# Build-phase script of the TwinPanes target: stamps where the binary came from into the
# built Info.plist, so the About window can show it without the app touching git at runtime.
# Every value is optional: a source archive without git, or a missing tool, leaves its key
# out and the About window leaves that row out. Keys match BuildInfoKey in TwinPanesCore.
set -uo pipefail

plist="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
[[ -f "$plist" ]] || { echo "error: Info.plist not found at $plist" >&2; exit 1; }

stamp() {
    local key=$1 value=$2
    /usr/libexec/PlistBuddy -c "Delete :$key" "$plist" 2>/dev/null || true
    [[ -n "$value" ]] || return 0
    /usr/libexec/PlistBuddy -c "Add :$key string $value" "$plist"
}

commit= ref= dirty=
if git -C "$SRCROOT" rev-parse --git-dir >/dev/null 2>&1; then
    commit=$(git -C "$SRCROOT" rev-parse --short=8 HEAD 2>/dev/null)
    ref=$(git -C "$SRCROOT" describe --tags --exact-match 2>/dev/null \
        || git -C "$SRCROOT" symbolic-ref --short -q HEAD 2>/dev/null \
        || echo "${GITHUB_REF_NAME:-}")
    # Untracked files never reach the binary; tracked edits do.
    if [[ -n "$commit" ]]; then
        if git -C "$SRCROOT" diff --quiet HEAD -- 2>/dev/null; then dirty=0; else dirty=1; fi
    fi
fi

# SOURCE_DATE_EPOCH keeps rebuilds of one commit byte-identical when a release sets it.
date=$(date -u -r "${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)

xcode=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$DEVELOPER_DIR/../version.plist" 2>/dev/null)
# TOOLCHAIN_DIR can name the Metal toolchain here, so ask xcrun for the compiler.
swift=$(xcrun swiftc --version 2>/dev/null \
    | sed -n 's/.*Swift version \([0-9][0-9.]*\).*/\1/p' | head -n 1)
toolchain=
[[ -n "$xcode" ]] && toolchain="Xcode $xcode"
[[ -n "$swift" ]] && toolchain="${toolchain:+$toolchain, }Swift $swift"

stamp TPGitCommit "$commit"
stamp TPGitRef "$ref"
stamp TPGitDirty "$dirty"
stamp TPBuildDate "$date"
stamp TPBuildConfiguration "$CONFIGURATION"
stamp TPToolchain "$toolchain"
