#!/bin/bash
# Re-signs a built macDeck.app with a stable identity, inside-out (Sparkle's nested code first),
# keeping each item's entitlements. Fails unless the result is valid and its designated requirement
# is tied to the certificate, not to the cdhash: that is what lets macOS keep Accessibility across updates.
#
# Usage: Scripts/sign-app.sh <path/to/macDeck.app> <identity SHA-1 (or name)> <keychain>
# Pass the SHA-1: then the requirement must name exactly that certificate, so a different
# certificate with the same name can never ship (it would break every user's Accessibility grant).
set -euo pipefail

app="${1:?app path}"
identity="${2:?signing identity}"
keychain="${3:?keychain path}"
bundle_id="io.github.pluralplay.macdeck"

sign() {
  codesign --force --timestamp=none --preserve-metadata=entitlements,flags \
    --keychain "$keychain" --sign "$identity" "$1"
}

sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
if [ -d "$sparkle" ]; then
  for xpc in "$sparkle"/XPCServices/*.xpc; do [ -e "$xpc" ] && sign "$xpc"; done
  [ -e "$sparkle/Autoupdate" ] && sign "$sparkle/Autoupdate"
  [ -e "$sparkle/Updater.app" ] && sign "$sparkle/Updater.app"
fi
for fw in "$app"/Contents/Frameworks/*.framework; do [ -e "$fw" ] && sign "$fw"; done
sign "$app"

codesign --verify --deep --strict "$app"
req="$(codesign -d -r- "$app" 2>&1)"
echo "$req" | grep '^designated'
# A self-signed certificate is its own root, so codesign may write either "leaf" or "root".
if ! echo "$req" | grep -Eq "identifier \"$bundle_id\" and certificate (leaf|root) = H\""; then
  echo "error: designated requirement is not tied to the signing certificate" >&2
  exit 1
fi
if [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
  sha1="$(echo "$identity" | tr 'A-F' 'a-f')"
  if ! echo "$req" | grep -q "H\"$sha1\""; then
    echo "error: signed with a certificate other than $identity" >&2
    exit 1
  fi
fi
