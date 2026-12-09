#!/bin/bash
# Prints a Sparkle appcast for one DMG, signed with the EdDSA key in $SPARKLE_PRIVATE_KEY
# (base64 of the 32-byte ed25519 seed, the format Sparkle's generate_keys exports).
# Usage: make-appcast.sh <dmg> <version> <build> <download-url> [notes.md]
set -euo pipefail
dmg=$1 version=$2 build=$3 url=$4 notes=${5:-}
: "${SPARKLE_PRIVATE_KEY:?SPARKLE_PRIVATE_KEY is not set}"

openssl=""
for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl "$(command -v openssl || true)"; do
    if [ -x "$c" ] && "$c" version | grep -q '^OpenSSL 3'; then openssl=$c; break; fi
done
[ -n "$openssl" ] || { echo "make-appcast: OpenSSL 3 is required for ed25519" >&2; exit 1; }

tmp=$(mktemp -d); chmod 700 "$tmp"; trap 'rm -rf "$tmp"' EXIT
seed=$(printf '%s' "$SPARKLE_PRIVATE_KEY" | base64 -d | xxd -p | tr -d '\n')
[ ${#seed} -eq 64 ] || { echo "make-appcast: the key must be a 32-byte seed" >&2; exit 1; }
# PKCS#8 wrapper for a raw ed25519 private key.
printf '302e020100300506032b657004220420%s' "$seed" | xxd -r -p > "$tmp/key.der"
"$openssl" pkey -inform DER -in "$tmp/key.der" -out "$tmp/key.pem"
signature=$("$openssl" pkeyutl -sign -rawin -inkey "$tmp/key.pem" -in "$dmg" | base64 | tr -d '\n')
length=$(wc -c < "$dmg" | tr -d ' ')
date=$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')
body=""
[ -n "$notes" ] && body=$(cat "$notes")

cat <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>macDeck</title>
    <item>
      <title>macDeck $version</title>
      <pubDate>$date</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[$body]]></description>
      <enclosure url="$url" length="$length" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
