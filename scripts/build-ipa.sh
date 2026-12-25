#!/bin/sh
# Builds an unsigned nel.ipa for SideStore and similar tools, which sign it with the user's own Apple account.
# Usage: scripts/build-ipa.sh [version]   (needs Xcode and XcodeGen)
set -eu

cd "$(dirname "$0")/.."
VERSION="${1:-}"
OUT="${OUT:-build}"

rm -rf "$OUT"
mkdir -p "$OUT/Payload"

xcodegen generate --quiet
xcodebuild build \
  -project Nel.xcodeproj -scheme Nel -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$OUT/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  ${VERSION:+MARKETING_VERSION="$VERSION"} \
  -quiet

cp -R "$OUT/DerivedData/Build/Products/Release-iphoneos/Nel.app" "$OUT/Payload/"
(cd "$OUT" && zip -qry nel.ipa Payload)
(cd "$OUT" && shasum -a 256 nel.ipa > nel.ipa.sha256)
rm -rf "$OUT/Payload" "$OUT/DerivedData"

cat "$OUT/nel.ipa.sha256"
