#!/bin/bash
# Checks the filter file on this Mac, raises its version, signs it and pushes it to main. GitHub then only checks
# the signature and copies the file to its public page. For the maintainer: it needs the key in the Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "$1" >&2; exit 1; }

filters=Packages/NelCore/Sources/NelCore/Resources/filters.json
[ "$(git symbolic-ref --quiet --short HEAD)" = main ] || fail "Only from main."
[ -z "$(git status --porcelain)" ] || fail "Commit or stash your changes first."
git fetch --quiet origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "main is not the same as on GitHub."

published=$(mktemp)
# The tree was clean, so if anything fails the two files go back to what they were.
trap 'rm -f "$published"; git restore --staged --worktree -- "$filters" "$filters.sig"' EXIT
curl --silent --show-error --fail --retry 3 --output "$published" https://arteepa.github.io/nel/filters/v1/filters.json
tool() { swift run --quiet --package-path Packages/NelCore nel-filters "$@"; }

tool bump "$filters"
tool validate "$filters"
tool lint "$filters" --base "$published"
(cd Packages/NelCore && swift test --quiet)
tool sign "$filters"
tool verify "$filters" "$filters.sig"
scripts/check-signed-filters.sh "$published"

git commit --quiet -m "Publish filters" -- "$filters" "$filters.sig"
git push origin main
