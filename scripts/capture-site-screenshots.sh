#!/bin/bash
# Retakes the website's screenshots (into build/site-shots) from a Debug build of the app on a
# made-up disk, mounted as /Volumes/Lakeside. Needs an unlocked screen on a Retina display,
# and cwebp (brew install webp). docs/DEVELOPMENT.md#website-screenshots
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
shots="$root/build/site-shots"
volume=/Volumes/Lakeside
limit=600     # seconds for the app to take every capture
width=1280    # pixels, the window's width in points
quality=82

command -v cwebp >/dev/null || { echo "cwebp is missing: brew install webp" >&2; exit 1; }
[ ! -e "$volume" ] || { echo "$volume is already mounted; eject it first" >&2; exit 1; }

work=$(mktemp -d)
app=
cleanup() {
    # An app that ran out of time is not a child of `open`, so it is stopped by its path.
    [ -z "$app" ] || pkill -f "$app/Contents/MacOS/" || true
    [ ! -e "$volume" ] || hdiutil detach "$volume" -force -quiet || true
    rm -rf "$work"
}
trap cleanup EXIT

derived="$work/build"
"$root/scripts/run-with-timeout.pl" "$limit" xcodebuild -project "$root/TwinPanes.xcodeproj" \
    -scheme TwinPanes -configuration Debug -derivedDataPath "$derived" -quiet build
app=$(find "$derived/Build/Products/Debug" -maxdepth 1 -name '*.app' | head -1)

hdiutil create -size 500m -type SPARSE -fs HFS+ -volname Lakeside -quiet "$work/lakeside"
hdiutil attach "$work/lakeside.sparseimage" -nobrowse -quiet
python3 "$root/scripts/site-demo-disk.py" "$volume"
mkdir "$volume/.captures"

# Opening the disk with the app is what lets the sandboxed app read and write it.
"$root/scripts/run-with-timeout.pl" "$limit" open -n -W -a "$app" \
    --stdout "$work/app.log" --stderr "$work/app.log" "$volume" --args --capture-screenshots
grep -q '^CAPTURED$' "$work/app.log" || { cat "$work/app.log" >&2; exit 1; }

rm -rf "$shots"
mkdir -p "$shots"
for png in "$volume"/.captures/*.png; do
    cwebp -quiet -q "$quality" -resize "$width" 0 "$png" -o "$shots/$(basename "$png" .png).webp"
done
echo "$(find "$shots" -name '*.webp' | wc -l | tr -d ' ') captures in build/site-shots. Look through them, then publish:"
echo "  node scripts/publish-site-screenshots.mjs"
