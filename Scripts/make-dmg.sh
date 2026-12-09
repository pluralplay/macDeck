#!/bin/bash
# Usage: scripts/make-dmg.sh path/to/macDeck.app out.dmg
# Builds a compressed disk image with the app and a link to /Applications.
set -euo pipefail
app="$1"; out="$2"
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/macDeck.app"
ln -s /Applications "$stage/Applications"
rm -f "$out"
hdiutil create -volname "macDeck" -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$out" >/dev/null
hdiutil verify "$out" >/dev/null
echo "$out"
