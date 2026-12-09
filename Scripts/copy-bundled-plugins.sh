#!/bin/bash
# Xcode build phase: copies the plugins marked "bundled" in PluginCatalog.json into the app's Resources/Plugins.
# Download-only plugins (large or Intel-only) stay out of the app.
set -euo pipefail
catalog="$SRCROOT/macDeck/Resources/PluginCatalog.json"
dest="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Plugins"
rm -rf "$dest"
mkdir -p "$dest"
i=0
while plutil -extract "plugins.$i" json -o /dev/null "$catalog" 2>/dev/null; do
    if folder=$(plutil -extract "plugins.$i.bundled" raw -o - "$catalog" 2>/dev/null); then
        case "$folder" in */*|.*|"") echo "error: bad bundled folder '$folder'" >&2; exit 1 ;; esac
        [ -f "$SRCROOT/Plugins/$folder/manifest.json" ] || { echo "error: Plugins/$folder is missing" >&2; exit 1; }
        rsync -a --exclude .DS_Store --exclude .gitignore "$SRCROOT/Plugins/$folder" "$dest/"
    fi
    i=$((i + 1))
done
echo "Copied $(ls "$dest" | wc -l | tr -d ' ') bundled plugins"
