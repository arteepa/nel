#!/bin/bash
# Builds the unsigned nel.ipa on this Mac and attaches it to a draft release on GitHub, named after the version in
# project.yml. Publishing the draft, by hand, creates the tag. Run it on main, after scripts/test-and-push.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "$1" >&2; exit 1; }

[ "$(git symbolic-ref --quiet --short HEAD)" = main ] || fail "Only from main."
[ -z "$(git status --porcelain)" ] || fail "Commit or stash your changes first."
git fetch --quiet --tags origin main
commit=$(git rev-parse HEAD)
[ "$commit" = "$(git rev-parse origin/main)" ] || fail "main is not the same as on GitHub."
[ -n "$(git ls-remote origin "refs/tested/$(git rev-parse 'HEAD^{tree}')")" ] || fail "These exact files have not passed scripts/test-and-push.sh."

version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"$/\1/p' project.yml)
latest=$(git tag --list 'v[0-9]*' --sort=-v:refname | head -n 1)
[ -n "$version" ] || fail "No MARKETING_VERSION in project.yml."
[ "v$version" != "$latest" ] && [ "$(printf '%s\n' "$latest" "v$version" | sort -V | tail -n 1)" = "v$version" ] ||
  fail "Version $version is not higher than the latest tag, $latest. Raise it in project.yml."

scripts/build-ipa.sh
notes=$(mktemp)
trap 'rm -f "$notes"' EXIT
{
  echo "Unsigned build for [SideStore](https://sidestore.io). See the README for how to install it."
  echo
  echo "SHA-256 of \`nel.ipa\`: \`$(cut -d' ' -f1 build/nel.ipa.sha256)\`"
} > "$notes"
gh release create "v$version" build/nel.ipa build/nel.ipa.sha256 --target "$commit" --draft \
  --title "nel $version" --notes-file "$notes" --generate-notes
