#!/bin/bash
# The last check before the filters are published, for a machine without Swift: publish-filters.yml runs it on
# Linux. Everything else is checked on the maintainer's Mac first (scripts/publish-filters.sh).
# Usage: scripts/check-signed-filters.sh <published filters.json, or an empty file if there is none>
# Exit code: 0 ready to publish, 3 not signed for these bytes, anything else is an error.
set -euo pipefail
published=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$(dirname "$0")/.."
core=Packages/NelCore/Sources/NelCore
filters=$core/Resources/filters.json
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

tr -d '[:space:]' < "$filters.sig" | openssl base64 -d -A > "$tmp/sig"
signed=false
# The same public keys as the app, each one wrapped as an Ed25519 key that OpenSSL can read.
for key in $(grep -oE '"[A-Za-z0-9+/]{43}="' "$core/FilterSignature.swift" | tr -d '"'); do
  { printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'; printf %s "$key" | openssl base64 -d -A; } > "$tmp/key.der"
  if openssl pkeyutl -verify -pubin -keyform DER -inkey "$tmp/key.der" -rawin -in "$filters" -sigfile "$tmp/sig" >/dev/null 2>&1; then
    signed=true
  fi
done
$signed || { echo "Not signed for these bytes."; exit 3; }

new=$(jq -e .version "$filters")
if [ -s "$published" ] && ! cmp -s "$filters" "$published"; then
  old=$(jq -e .version "$published")
  # Phones ignore a file whose version is not higher than the one they have.
  [ "$new" -gt "$old" ] || { echo "Version $new is not higher than the published $old." >&2; exit 1; }
fi
echo "ok: version $new, signed"
