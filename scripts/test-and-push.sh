#!/bin/bash
# Runs every test on this Mac and, if they pass, pushes the current branch. It first pushes a mark,
# refs/tested/<tree>, so that GitHub does not repeat the tests for exactly this content.
# To leave the tests to GitHub, use a plain `git push`.
#
# It uses a simulator of its own, "nel tests", created the first time, so it does not disturb one in use.
# SIM=<simulator UDID> picks another.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$1" >&2; exit 1; }
is_clean() { [ -z "$(git status --porcelain)" ]; }

branch=$(git symbolic-ref --quiet --short HEAD) || fail "Check out a branch first."
[ "$branch" != main ] || fail "Not from main: use a branch and a pull request."
is_clean || fail "Commit or stash your changes first: the tests must run on what is pushed."
git fetch --quiet origin main
# GitHub tests the branch merged into main, which is the same content only if main is already in it.
git merge-base --is-ancestor origin/main HEAD || fail "main has moved on. Run: git merge origin/main"

commit=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD^{tree}')

if [ -n "$(git ls-remote origin "refs/tested/$tree")" ]; then
  echo "This content already passed."
else
  sim=${SIM:-$(xcrun simctl list devices available | grep -E '^ +nel tests \(' | grep -m1 -oE '[0-9A-F-]{36}' || true)}
  [ -n "$sim" ] || sim=$(xcrun simctl create "nel tests" "iPhone 17")
  filters=Packages/NelCore/Sources/NelCore/Resources/filters.json
  swift run --package-path Packages/NelCore nel-filters validate "$filters"
  swift run --package-path Packages/NelCore nel-filters lint "$filters"
  (cd Packages/NelCore && swift test)
  xcodegen generate
  xcodebuild test -quiet -project Nel.xcodeproj -scheme Nel \
    -destination "platform=iOS Simulator,id=$sim" CODE_SIGNING_ALLOWED=NO
  is_clean && [ "$(git rev-parse HEAD)" = "$commit" ] || fail "Files changed during the tests. Nothing was pushed."
  git push --quiet origin "$commit:refs/tested/$tree"
fi
git push --set-upstream origin "$commit:refs/heads/$branch"
