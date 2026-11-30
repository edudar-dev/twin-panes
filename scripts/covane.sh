#!/bin/bash
# Runs Covane, the coverage report tool (https://github.com/edudar/covane), with the
# arguments given: the release pinned in scripts/covane.lock, downloaded once into
# build/tools/covane/<version>/ and checked against the pinned SHA-256 on every run, so
# nothing unverified runs. Set COVANE to an executable to run that instead, such as an
# unreleased build of Covane.
set -euo pipefail

if [ -n "${COVANE:-}" ]; then
    exec "$COVANE" "$@"
fi

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=covane.lock
source "$root/scripts/covane.lock"
bundle="covane-$COVANE_VERSION.artifactbundle"
url="https://github.com/edudar/covane/releases/download/v$COVANE_VERSION/$bundle.zip"
cache="$root/build/tools/covane/$COVANE_VERSION"
zip_file="$cache/$bundle.zip"

mkdir -p "$cache"
if [ ! -f "$zip_file" ]; then
    if ! curl -fsSL --retry 3 -o "$zip_file.download" "$url"; then
        rm -f "$zip_file.download"
        echo "covane.sh: could not download $url" >&2
        exit 1
    fi
    mv "$zip_file.download" "$zip_file"
fi

actual=$(shasum -a 256 "$zip_file" | cut -d ' ' -f 1)
if [ "$actual" != "$COVANE_SHA256" ]; then
    rm -f "$zip_file"
    rm -rf "${cache:?}/$bundle"
    echo "covane.sh: $bundle.zip has SHA-256 $actual, expected $COVANE_SHA256;" \
        "deleted it" >&2
    exit 1
fi

# Unpacked from the verified zip on every run, so a changed binary in the cache is
# replaced rather than run.
unzip -q -o "$zip_file" -d "$cache"
exec "$cache/$bundle/covane-$COVANE_VERSION-macos/bin/covane" "$@"
